//
//  MemoryView.swift
//  TI994A
//
//  Created by Mike Riccio on 1/21/24.
//

import SwiftUI

struct MemoryPoolView: View {
    @Bindable private var model: MemoryPoolViewModel
    private let id: AppWindowId
    private let title: String

    /// - Parameters:
    ///   - model: The window's memory view model, owned by `AppModel`.
    ///   - id: Window this view lives in, used for visibility tracking.
    ///   - title: Optional label shown before "Address:".
    init(model: MemoryPoolViewModel, id: AppWindowId, title: String? = nil) {
        self.model = model
        self.id = id
        if let t = title {
            self.title = t + " "
        } else {
            self.title = ""
        }
    }

    var body: some View {
        ZStack {
            HostingWindowFinder { window in
                if let window = window {
                    AppModel.shared.registerWindow(self.id, window.windowNumber)
                }
            }

            VStack(alignment: .leading) {
                if (model.samsStatus != nil) {
                    Picker("", selection: $model.source) {
                        Text("CPU").tag(MemoryPoolViewModel.Source.cpu)
                        Text("SAMS Page").tag(MemoryPoolViewModel.Source.samsPage)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }

                HStack {
                    if (model.isShowingSAMSPage) {
                        Text("Page:").bold()
                        TextField("", value: $model.samsPage, formatter: HexByteFormatter())
                            .hexByteSize()
                            .fixedSize()
                        Text("Offset:").bold()
                        TextField("", value: $model.samsOffset, formatter: HexWordFormatter())
                            .hexWordSize()
                            .fixedSize()
                    } else {
                        Text("\(title) Address:").bold()
                        TextField("", value: $model.startAddress, formatter: HexWordFormatter())
                            .hexWordSize()
                            .fixedSize()
                    }
                    Spacer()
                }

                if let status = model.samsStatus {
                    SAMSMapperView(status: status) { page in
                        model.showSAMSPage(page)
                    }
                    .equatable()
                }

                Text("")

                // Rows are preformatted by the model and only change when the bytes do.
                // Equatable rows let SwiftUI skip the ones whose text is unchanged.
                // While the CPU is paused, editable rows show their hex in a text field.
                ForEach(model.rows) { row in
                    MemoryRowView(row: row) { text in
                        model.edit(row: row.id, text: text)
                    }
                    .equatable()
                }
            }
            .padding(20.0)
        .font(.body.monospaced())
        }
    }
}


/// The SuperAMS mapper: its mode, and the page in each RAM block. Clicking a page shows it in
/// the SAMS Page view.
private struct SAMSMapperView: View, Equatable {
    let status: SAMSStatus
    let showPage: (UInt8) -> Void

    nonisolated static func == (lhs: SAMSMapperView, rhs: SAMSMapperView) -> Bool {
        return lhs.status == rhs.status
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("SAMS:").bold()
                Text(status.isMappingEnabled ? "Mapping" : "Transparent")
                if (status.isMapperAccessEnabled) {
                    Text("· registers at >4000")
                }
            }
            Grid(alignment: .leading, horizontalSpacing: 6, verticalSpacing: 2) {
                GridRow {
                    Text("Block").bold()
                    ForEach(Array(SAMSMemory.ramBlocks.enumerated()), id: \.offset) { _, block in
                        Text(verbatim: String(format: ">%X000", block))
                    }
                }
                GridRow {
                    Text("Page").bold()
                    ForEach(Array(status.pages.enumerated()), id: \.offset) { _, page in
                        Button(String(format: ">%02X", page)) {
                            showPage(page)
                        }
                        .buttonStyle(.link)
                        .help("Show SAMS page >\(String(format: "%02X", page))")
                    }
                }
            }
        }
    }
}


/// Sizes the Memory Explorer window: taller while the SuperAMS controls are shown.
struct MemoryExplorerWindowContent: View {
    let model: MemoryPoolViewModel

    var body: some View {
        MemoryPoolView(model: model, id: .memoryExplorer, title: "CPU")
            .fixedWindowContentSize(width: 610, height: model.samsStatus != nil ? 470 : 410)
    }
}


/// One line of a memory dump.
private struct MemoryRowView: View, Equatable {
    let row: MemoryRow
    let commit: (String) -> Void

    nonisolated static func == (lhs: MemoryRowView, rhs: MemoryRowView) -> Bool {
        return lhs.row == rhs.row
    }

    var body: some View {
        HStack {
            Text(verbatim: row.address).bold()
            if (row.isEditable) {
                MemoryRowHexField(hex: row.hex, commit: commit)
            } else {
                Text(verbatim: row.hex)
            }
            Text(" ")
            Text(verbatim: row.ascii)
        }
    }
}


/// A row's hex values, editable while the CPU is paused. Return or leaving the field applies
/// the edit; values that can't be edited come back as they were.
private struct MemoryRowHexField: View {
    let hex: String
    let commit: (String) -> Void

    @State private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField("", text: $text)
            .textFieldStyle(.plain)
            .font(.body.monospaced())
            .frame(width: 8 * CGFloat(hex.count) + 9)
            .fixedSize()
            .focused($isFocused)
            .onAppear { text = hex }
            .onChange(of: hex) { text = hex }
            .onSubmit { apply() }
            .onChange(of: isFocused) {
                if (!isFocused) {
                    apply()
                }
            }
    }

    private func apply() {
        guard (text != hex) else { return }
        let edited = text
        // Show the row's current values until the model rebuilds it with the edit
        text = hex
        commit(edited)
    }
}


#Preview {
    MemoryPoolView(model: AppModel.shared.cpuMemoryViewModel, id: .memoryExplorer, title: "CPU")
}
