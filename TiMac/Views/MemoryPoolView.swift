//
//  MemoryView.swift
//  TiMac
//
//  Created by Mike Riccio on 1/21/24.
//

import SwiftUI

struct MemoryPoolView: View {
    @Bindable private var model: MemoryPoolViewModel
    private let id: AppWindowId
    private let title: String
    @State private var rowFocus = HexRowFocus()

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

            // Each part is a view of its own that reads only its own model values, so the 20 Hz
            // refresh re-renders just the rows: re-rendering the pickers and address fields with
            // them updated their AppKit controls every time
            VStack(alignment: .leading) {
                MemoryPoolHeader(model: model, title: title)

                MemoryPoolSAMSMapper(model: model)

                Text("")

                MemoryPoolRows(model: model, focus: rowFocus)
            }
            .padding(20.0)
        .font(.body.monospaced())
        }
    }
}


/// The source and address controls, and the Hex/Disassembly picker.
private struct MemoryPoolHeader: View {
    @Bindable var model: MemoryPoolViewModel
    let title: String

    var body: some View {
        if (model.samsStatus != nil) {
            Picker("", selection: $model.source) {
                Text("CPU").tag(MemoryPoolViewModel.Source.cpu)
                Text("SAMS Page").tag(MemoryPoolViewModel.Source.samsPage)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
        }

        if let status = model.grommy2Status {
            Picker("Grommy2 >0000–>5FFF:", selection: $model.grommy2View) {
                Text("Active").tag(Grommy2.View?.none)
                ForEach(Grommy2.View.allCases) { view in
                    Text(view.title).tag(Grommy2.View?.some(view))
                }
            }
            .automationPickerStyle()
            .fixedSize()
            Text(status)
                .font(.caption)
                .foregroundStyle(.secondary)
        }

        HStack {
            if (model.isShowingSAMSPage) {
                Text("Page:").bold()
                TextField("", value: $model.samsPage, formatter: HexFormatters.word)
                    .hexWordSize()
                    .fixedSize()
                Text("Offset:").bold()
                TextField("", value: $model.samsOffset, formatter: HexFormatters.word)
                    .hexWordSize()
                    .fixedSize()
            } else {
                Text("\(title) Address:").bold()
                TextField("", value: $model.startAddress, formatter: HexFormatters.word)
                    .hexWordSize()
                    .fixedSize()
            }
            Spacer()
            PagingButtons(isDisassembly: model.showsDisassembly, canGoBack: model.canPageBack,
                          canGoForward: model.canPageForward, back: model.pageBack, forward: model.pageForward)
            if (model.canDisassemble) {
                Picker("", selection: $model.showsDisassembly) {
                    Text("Hex").tag(false)
                    Text("Disassembly").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
        }
    }
}


private struct MemoryPoolSAMSMapper: View {
    let model: MemoryPoolViewModel

    var body: some View {
        if let status = model.samsStatus {
            SAMSMapperView(status: status) { page in
                model.showSAMSPage(page)
            }
            .equatable()
        }
    }
}


/// The dump. Rows are preformatted by the model and only change when the bytes do.
/// Equatable rows let SwiftUI skip the ones whose text is unchanged.
/// While the CPU is paused, editable rows show their hex in a text field.
private struct MemoryPoolRows: View {
    let model: MemoryPoolViewModel
    let focus: HexRowFocus

    var body: some View {
        if (model.showsDisassembly) {
            MemoryDisassemblyView(lines: model.disassembly, pc: model.pc)
        } else {
            ForEach(model.rows) { row in
                MemoryRowView(row: row, focus: focus) { text in
                    model.edit(row: row.id, text: text)
                }
                .equatable()
            }
        }
    }
}


/// The SuperAMS mapper: its mode, and the page in each RAM block. Clicking a page shows it in
/// the SAMS Page view.
private struct SAMSMapperView: View, Equatable {
    let status: SAMSStatus
    let showPage: (Int) -> Void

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
                        Button(status.pageText(page)) {
                            showPage(page)
                        }
                        .buttonStyle(.link)
                        .help("Show SAMS page \(status.pageText(page))")
                    }
                }
            }
        }
    }
}


/// Back and forward arrows. In hex they move 256 bytes. In a disassembly forward starts at the
/// line after the last one shown, and back returns to where the last forward step began.
struct PagingButtons: View {
    let isDisassembly: Bool
    let canGoBack: Bool
    let canGoForward: Bool
    let back: () -> Void
    let forward: () -> Void
    @State private var anchor = WindowAnchor()

    var body: some View {
        HStack(spacing: 4) {
            Button(action: { anchor.endEditing(); back() }) {
                Image(systemName: "chevron.left")
            }
            .disabled(!canGoBack)
            .help(isDisassembly ? "Back to the previous start address" : "Previous 256 bytes")
            Button(action: { anchor.endEditing(); forward() }) {
                Image(systemName: "chevron.right")
            }
            .disabled(!canGoForward)
            .help(isDisassembly ? "Continue from the line after the last one shown" : "Next 256 bytes")
        }
        .fixedSize()
        .background(WindowAnchorView(anchor: anchor))
    }
}


/// The arrows' window. A text field being edited keeps showing its own text, so after typing
/// an address and Return the field would go on showing it while the arrows moved the rows.
@MainActor
private final class WindowAnchor {
    weak var view: NSView?

    /// Ends the edit (applying it, as leaving the field does) so the field follows the model again.
    func endEditing() {
        if let window = view?.window, (window.firstResponder as? NSTextView)?.isFieldEditor == true {
            window.makeFirstResponder(nil)
        }
    }
}


private struct WindowAnchorView: NSViewRepresentable {
    let anchor: WindowAnchor

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        anchor.view = view
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}


/// TMS9900 or GPL disassembly from the start address; what doesn't decode shows as DATA.
struct MemoryDisassemblyView: View {
    let lines: [MemoryPoolViewModel.DisassemblyLine]
    let pc: UInt16?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(lines) { entry in
                HStack(spacing: 8) {
                    Text(entry.address == pc ? "▶" : " ")
                        .foregroundStyle(Color.accentColor)
                    Text(verbatim: entry.label).bold()
                    Text(verbatim: entry.code)
                        .frame(width: 130, alignment: .leading)
                        .foregroundStyle(.secondary)
                    Text(verbatim: entry.text)
                        .lineLimit(1)
                }
            }
        }
    }
}


/// Sizes the Memory Explorer window: fixed width, as tall as its rows (taller while the SuperAMS controls are shown).
struct MemoryExplorerWindowContent: View {
    let model: MemoryPoolViewModel

    var body: some View {
        MemoryPoolView(model: model, id: .memoryExplorer, title: "CPU")
            .frame(width: 610, alignment: .topLeading)
            .fixedSize(horizontal: false, vertical: true)
    }
}


/// One line of a memory dump.
struct MemoryRowView: View, Equatable {
    let row: MemoryRow
    /// Moves the keyboard between this dump's rows
    let focus: HexRowFocus
    let commit: (String) -> Void

    nonisolated static func == (lhs: MemoryRowView, rhs: MemoryRowView) -> Bool {
        return lhs.row == rhs.row
    }

    var body: some View {
        HStack {
            Text(verbatim: row.address).bold()
            if (row.isEditable) {
                // Editable while the CPU is paused, a value at a time; applied when the row is left
                HexRowField(hex: row.hex, row: row.id, focus: focus, commit: commit)
                    .frame(width: 8 * CGFloat(row.hex.count) + 9)
                    .fixedSize()
            } else {
                // A hidden field keeps the editable row's height, so rows don't move on pause/resume.
                HiddenTextFieldSizer(width: 8 * CGFloat(row.hex.count) + 9, isPlain: true)
                    .overlay(alignment: .leading) { Text(verbatim: row.hex) }
            }
            Text(" ")
            if (row.isEditable) {
                // A click on a character selects its byte (or the word holding it) in the hex
                let characters = Array(row.ascii)
                let tokenCount = row.hex.split(separator: " ").count
                HStack(spacing: 0) {
                    ForEach(characters.indices, id: \.self) { i in
                        Text(verbatim: String(characters[i]))
                            .contentShape(Rectangle())
                            .onTapGesture {
                                focus.focus(row: row.id, token: i * tokenCount / characters.count)
                            }
                    }
                }
            } else {
                Text(verbatim: row.ascii)
            }
        }
    }
}


#Preview {
    MemoryPoolView(model: AppModel.shared.cpuMemoryViewModel, id: .memoryExplorer, title: "CPU")
}
