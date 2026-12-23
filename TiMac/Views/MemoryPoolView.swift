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

                MemoryPoolCardMappers(model: model)

                MemoryFindBar(model: model)

                Text("")

                MemoryPoolRows(model: model, focus: rowFocus)
            }
            .padding(20.0)
        .font(.body.monospaced())
        }
        .focusedSceneValue(\.hexEditable, model)
        .focusedSceneValue(\.textFinder, model.showsDisassembly ? model.disassemblyFinder : nil)
        .onAppear {
            rowFocus.onSelect = { [model] row, columns, extend in
                model.selectInRow(row, columns: columns, extend: extend)
            }
        }
    }
}


/// The source and address controls, and the Hex/Disassembly picker.
private struct MemoryPoolHeader: View {
    @Bindable var model: MemoryPoolViewModel
    let title: String

    private var sourcePicker: some View {
        Picker("Source:", selection: $model.source) {
            Text("CPU").tag(MemoryPoolViewModel.Source.cpu)
            ForEach(model.cardStatuses, id: \.name) { status in
                Text(status.isDSR ? status.name : "\(status.name) Page").tag(MemoryPoolViewModel.Source.cardPage(status.name))
            }
        }
    }

    var body: some View {
        if (model.onlyCard != nil) {
            EmptyView()
        } else if (model.cardStatuses.count > 2) {
            // Each card's DSR is a source too: too many for segments
            sourcePicker
                .pickerStyle(.menu)
                .fixedSize()
        } else if (!model.cardStatuses.isEmpty) {
            sourcePicker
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
            if (model.isShowingCardPage) {
                if (model.cardStatus?.pageCount != 1) {
                    Text("Page:").bold()
                    TextField("", value: $model.cardPage, formatter: HexFormatters.word)
                        .hexWordSize()
                        .fixedSize()
                }
                Text("Offset:").bold()
                TextField("", value: $model.cardOffset, formatter: HexFormatters.word)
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
            if (model.showsDisassembly && model.hasListing) {
                ListingToggle(isOn: $model.showsListing)
            }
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


private struct MemoryPoolCardMappers: View {
    let model: MemoryPoolViewModel

    var body: some View {
        // A DSR's strip only while it's shown: every card has one
        ForEach(model.cardStatuses.filter { !$0.isDSR || model.source == .cardPage($0.name) }, id: \.name) { status in
            CardMapperView(status: status) { page in
                model.showCardPage(status.name, page)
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
            if (model.isListing) {
                ListingScroller {
                    MemoryDisassemblyView(lines: model.disassembly, pc: model.pc, finder: model.disassemblyFinder,
                                          minimumRows: MemoryPoolViewModel.disassemblyLines)
                }
                // The rows and a scroll bar, so the window keeps its height without one
                .frame(minHeight: 447, alignment: .top)
            } else {
                MemoryDisassemblyView(lines: model.disassembly, pc: model.pc, finder: model.disassemblyFinder)
            }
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


/// A card's mapping: its mode, and the page each CPU block shows. Clicking a page shows it in
/// the card's page view.
private struct CardMapperView: View, Equatable {
    let status: CardRAMStatus
    let showPage: (Int) -> Void

    nonisolated static func == (lhs: CardMapperView, rhs: CardMapperView) -> Bool {
        return lhs.status == rhs.status
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("\(status.name):").bold()
                Text(status.mode)
            }
            if (!status.blocks.isEmpty) {
                Grid(alignment: .leading, horizontalSpacing: 6, verticalSpacing: 2) {
                    GridRow {
                        Text("Block").bold()
                        ForEach(Array(status.blocks.enumerated()), id: \.offset) { _, block in
                            Text(verbatim: block)
                        }
                    }
                    GridRow {
                        Text("Page").bold()
                        ForEach(Array(status.pages.enumerated()), id: \.offset) { _, page in
                            if let page {
                                Button(status.pageText(page)) {
                                    showPage(page)
                                }
                                .buttonStyle(.link)
                                .help("Show \(status.name) page \(status.pageText(page))")
                            } else {
                                Text("—")
                                    .help("Past the card's RAM")
                            }
                        }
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


/// The Find bar for the dump shown: bytes in hex, text in the disassembly.
private struct MemoryFindBar: View {
    let model: MemoryPoolViewModel

    var body: some View {
        if (model.showsDisassembly) {
            TextFindBar(finder: model.disassemblyFinder)
        } else {
            HexFindBar(dump: model)
        }
    }
}


/// Scrolls source lines sideways when they're longer than the view
struct ListingScroller<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView(.horizontal) {
            content
        }
        .scrollIndicators(.visible)
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
    }
}


/// Shown once a listing is loaded
struct ListingToggle: View {
    @Binding var isOn: Bool

    var body: some View {
        Toggle("Listing", isOn: $isOn)
            .toggleStyle(.checkbox)
            .help("Show the source lines and comments of the listing loaded with Load Symbols…")
    }
}


/// TMS9900 or GPL disassembly from the start address; what doesn't decode shows as DATA. With a listing,
/// its source lines instead.
struct MemoryDisassemblyView: View {
    let lines: [MemoryPoolViewModel.DisassemblyLine]
    let pc: UInt16?
    let finder: TextFinder
    /// Blank rows fill the view up to these, so that a window as tall as its rows keeps its size
    var minimumRows = 0

    var body: some View {
        let found = finder.found as? Int
        let rows = lines.reduce(0) { $0 + 1 + $1.above.count }
        VStack(alignment: .leading, spacing: 2) {
            ForEach(lines) { entry in
                ForEach(Array(entry.above.enumerated()), id: \.offset) { _, line in
                    HStack(spacing: 8) {
                        Text(" ")
                        Text(verbatim: entry.label).hidden()
                        Text(" ").frame(width: 130)
                        Text(verbatim: line)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .help(line)
                    }
                }
                HStack(spacing: 8) {
                    Text(entry.address == pc ? "▶" : " ")
                        .foregroundStyle(Color.accentColor)
                    Text(verbatim: entry.label).bold()
                    Text(verbatim: entry.code)
                        .frame(width: 130, alignment: .leading)
                        .foregroundStyle(.secondary)
                    if let symbol = entry.symbol {
                        Text(verbatim: symbol).bold()
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(width: 100, alignment: .leading)
                            .help(symbol)
                    }
                    Text(verbatim: entry.text)
                        .lineLimit(1)
                        .help(entry.source ?? "")
                }
                .background(Int(entry.address) == found ? HexRowMetrics.selectionColor : Color.clear)
            }
            ForEach(0..<max(0, minimumRows - rows), id: \.self) { _ in
                Text(" ")
            }
        }
    }
}


/// Sizes the Memory Explorer window: fixed width, as tall as its rows (taller while the SuperAMS controls are shown).
struct MemoryExplorerWindowContent: View {
    let model: MemoryPoolViewModel

    var body: some View {
        MemoryPoolView(model: model, id: .memoryExplorer, title: "CPU")
            .frame(width: model.isListing ? 860 : 610, alignment: .topLeading)
            .fixedSize(horizontal: false, vertical: true)
    }
}


/// One line of a memory dump. A click selects a byte (or the word holding it), Shift-click
/// extends the selection; in editable rows the hex is a field, which reports its own clicks.
struct MemoryRowView: View, Equatable {
    let row: MemoryRow
    /// Moves the keyboard between this dump's rows, and reports selections
    let focus: HexRowFocus
    let commit: (String) -> Void

    nonisolated static func == (lhs: MemoryRowView, rhs: MemoryRowView) -> Bool {
        return lhs.row == rhs.row
    }

    private typealias Metrics = HexRowMetrics

    var body: some View {
        HStack {
            Text(verbatim: row.address).bold()
            Group {
                if (row.isEditable) {
                    // Editable while the CPU is paused, a value at a time; applied when the row is left
                    HexRowField(hex: row.hex, row: row.id, focus: focus, commit: commit)
                        .frame(width: 8 * CGFloat(row.hex.count) + 9)
                        .fixedSize()
                } else {
                    // A hidden field keeps the editable row's height, so rows don't move on pause/resume.
                    HiddenTextFieldSizer(width: 8 * CGFloat(row.hex.count) + 9, isPlain: true)
                        .overlay(alignment: .leading) {
                            Text(verbatim: row.hex)
                                .contentShape(Rectangle())
                                .onTapGesture { location in
                                    let pitch = CGFloat(2 * row.bytesPerValue + 1) * Metrics.charWidth
                                    select(column: Int(max(0, location.x) / pitch) * row.bytesPerValue)
                                }
                        }
                }
            }
            .background(alignment: .leading) { hexSelection }
            Text(" ")
            Text(verbatim: row.ascii)
                .contentShape(Rectangle())
                .background(alignment: .leading) { asciiSelection }
                .onTapGesture { location in
                    let spans = Metrics.characterSpans(row.ascii)
                    let column = spans.lastIndex { $0.x <= location.x } ?? 0
                    if (row.isEditable && !NSEvent.modifierFlags.contains(.shift)) {
                        // Selects its byte (or the word holding it) in the hex field
                        focus.focus(row: row.id, token: column / row.bytesPerValue)
                    } else {
                        select(column: column)
                    }
                }
        }
    }

    /// Selects the value holding a byte, or extends the selection to it with Shift.
    private func select(column: Int) {
        let first = min(column, 15) / row.bytesPerValue * row.bytesPerValue
        focus.onSelect?(row.id, first..<(first + row.bytesPerValue), NSEvent.modifierFlags.contains(.shift))
    }

    @ViewBuilder private var hexSelection: some View {
        if let selected = row.selected {
            let pitch = CGFloat(2 * row.bytesPerValue + 1) * Metrics.charWidth
            let first = selected.lowerBound / row.bytesPerValue
            let last = (selected.upperBound - 1) / row.bytesPerValue
            Metrics.selectionColor
                .frame(width: CGFloat(last - first + 1) * pitch - Metrics.charWidth)
                .offset(x: (row.isEditable ? Metrics.fieldInset : 0) + CGFloat(first) * pitch)
        }
    }

    @ViewBuilder private var asciiSelection: some View {
        let spans = Metrics.characterSpans(row.ascii)
        if let selected = row.selected, selected.upperBound <= spans.count {
            let start = spans[selected.lowerBound].x
            let last = spans[selected.upperBound - 1]
            Metrics.selectionColor
                .frame(width: last.x + last.width - start)
                .offset(x: start)
        }
    }
}


#Preview {
    MemoryPoolView(model: AppModel.shared.cpuMemoryViewModel, id: .memoryExplorer, title: "CPU")
}
