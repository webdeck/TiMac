//
//  BasicView.swift
//  TiMac
//
//  The BASIC Explorer (TI BASIC or Extended BASIC): the running program's listing (current line,
//  line breakpoints, XB's SUBs) beside its variables, value stack, pointers and open files, and
//  in XB its sprites and CALL LINK names. See docs/basic-explorer.md.
//

import SwiftUI

struct BasicView: View {
    private let model = AppModel.shared.basicViewModel
    // Here, not in the TabView: it is rebuilt whenever a program appears, and went back to Variables
    @State private var tab = 0

    private var tabCount: Int { model.isABasic ? 7 : model.isBasicII ? 5 : model.isExtended ? 6 : 4 }

    var body: some View {
        ZStack {
            HostingWindowFinder { window in
                if let window = window {
                    AppModel.shared.registerWindow(.basicExplorer, window.windowNumber)
                }
            }

            VStack(alignment: .leading) {
                BasicToolbar(model: model)
                if (model.isActive) {
                    HSplitView {
                        // The listing takes the width the tabs don't need
                        BasicListing(model: model)
                            .frame(minWidth: 300, maxWidth: .infinity)
                            .layoutPriority(1)
                        ExplorerTabs(selection: $tab, tabs: Array(0..<tabCount),
                                     title: { ["Variables", "Stack", "Pointers", "Files", "Sprites", "Links", "Status"][$0] }) { tab in
                            switch tab {
                            case 0: BasicVariables(model: model)
                            case 1: BasicStack(model: model)
                            case 2: BasicPointers(model: model)
                            case 3: BasicFiles(model: model)
                            case 4: BasicSprites(model: model)
                            case 5: BasicLinks(model: model)
                            default: BasicStatus(model: model)
                            }
                        }
                        .onChange(of: tabCount) { _, count in
                            if (tab >= count) {
                                tab = 0
                            }
                        }
                        // Wide enough for ABASIC's seven tabs (557) and the Sprites tab's seven columns
                        .frame(minWidth: 560, idealWidth: 560)
                        .padding(.leading, 8)
                    }
                } else {
                    Spacer()
                    Text(model.isNativeMode ? "No ABASIC here: no MDOS task is running it"
                         : "No BASIC program here: its scratchpad pointers aren't valid (another program, or paused in a DSR that borrows them)")
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                    Spacer()
                }
            }
            .padding(16)
        }
    }
}


private struct BasicToolbar: View {
    let model: BasicViewModel

    var body: some View {
        HStack {
            if (model.isRunning) {
                Button { model.pause() } label: { RunButtonLabel(isPause: true) }
                    .labelStyle(.iconOnly)
                    .disabled(!model.isProgramRunning)
            } else {
                Button { model.resume() } label: { RunButtonLabel(isPause: false) }
                    .labelStyle(.iconOnly)
                    .disabled(!model.isProgramRunning)
                    .help("Play: resume the program; with no program running, use the CPU Explorer")
            }
            Button("Step Line", systemImage: "forward.end.fill") { model.stepLine() }
                .labelStyle(.iconOnly)
                .disabled(model.isRunning || !model.hasLineStart || !model.isProgramRunning)
                .help("Step Line: run to the start of the next program line")
            Button("Step Over", systemImage: "forward.end.alt.fill") { model.stepOver() }
                .labelStyle(.iconOnly)
                .disabled(!model.canStepOver)
                .help("Step Over: paused at the start of a GOSUB line (or an Extended BASIC or ABASIC CALL of one of the program's SUBs), run the subroutine and stop at the line after it")
            if (model.isABasic) {
                Button("Step Statement", systemImage: "forward.frame.fill") { model.stepStatement() }
                    .labelStyle(.iconOnly)
                    .disabled(model.isRunning || !model.isProgramRunning)
                    .help("Step Statement: run to the next statement, also inside a line with ::")
            }
            Spacer().frame(width: 16)
            if let line = model.snapshot.currentLine {
                Text("Line \(line)").bold().monospacedDigit()
                if let sub = model.snapshot.lines.first(where: { $0.number == line })?.subprogram {
                    Text("in SUB \(sub)").foregroundStyle(.secondary)
                }
                if (model.isAtLineStart) {
                    Text("(about to run)").foregroundStyle(.secondary)
                } else if (model.isAtLineDone) {
                    Text("(runs next)").foregroundStyle(.secondary)
                }
            } else if (model.isAtLineDone) {
                Text("Last line done: the program ends").foregroundStyle(.secondary)
            } else if (model.isActive) {
                Text(model.snapshot.isRunning ? "Running" : "No program running").foregroundStyle(.secondary)
            }
            Spacer()
            if (model.isActive) {
                Text(verbatim: model.snapshot.dialect + (model.snapshot.programInCPU ? ", program in 32K" : ""))
                    .foregroundStyle(.secondary)
            }
            if (!model.hasLineStart) {
                Text("This console ROM has no TI BASIC line loop: no stepping or line breakpoints")
                    .foregroundStyle(.orange)
            }
        }
    }
}


/// The program, one line per row: a breakpoint dot, the line number and the text. Extended
/// BASIC's SUBs each get a section after the main program.
private struct BasicListing: View {
    let model: BasicViewModel

    /// Runs of lines in the same SUB (nil: the main program)
    private var sections: [(id: Int, sub: String?, lines: [BasicLine])] {
        var result: [(id: Int, sub: String?, lines: [BasicLine])] = []
        for line in model.snapshot.lines {
            if let last = result.last, last.sub == line.subprogram {
                result[result.count - 1].lines.append(line)
            } else {
                result.append((line.number, line.subprogram, [line]))
            }
        }
        return result
    }

    var body: some View {
        ScrollViewReader { proxy in
            let sections = self.sections
            let hasSubs = sections.contains { $0.sub != nil }
            List {
                ForEach(sections, id: \.id) { section in
                    if (hasSubs) {
                        Section(section.sub.map { "SUB \($0)" } ?? "Main program") {
                            ForEach(section.lines) { row($0) }
                        }
                    } else {
                        ForEach(section.lines) { row($0) }
                    }
                }
            }
            .onChange(of: model.snapshot.currentLine) { _, line in
                if let line = line {
                    proxy.scrollTo(line)
                }
            }
        }
    }

    /// The line, with the statement being run marked (ABASIC)
    private func text(_ line: BasicLine) -> AttributedString {
        var text = AttributedString(line.text)
        if (line.number == model.snapshot.currentLine), let range = model.snapshot.statement, range.upperBound <= text.characters.count {
            let start = text.index(text.startIndex, offsetByCharacters: range.lowerBound)
            text[start..<text.index(start, offsetByCharacters: range.count)].backgroundColor = .accentColor.opacity(0.45)
        }
        return text
    }

    private func row(_ line: BasicLine) -> some View {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    let hasBreakpoint = model.hasLineBreakpoint(line.number)
                    Button {
                        model.toggleLineBreakpoint(line.number)
                    } label: {
                        Image(systemName: hasBreakpoint ? "circle.fill" : "circle")
                            .foregroundStyle(hasBreakpoint ? .red : .secondary.opacity(0.4))
                    }
                    .buttonStyle(.plain)
                    .help("Break when this line is about to run")
                    Text(verbatim: String(line.number)).bold()
                        .frame(width: 48, alignment: .trailing)
                    Text(text(line))
                        .textSelection(.enabled)
                    Spacer(minLength: 0)
                }
                .font(.body.monospaced())
                .listRowBackground(line.number == model.snapshot.currentLine ? Color.accentColor.opacity(0.25) : nil)
                .id(line.number)
    }
}


/// Every variable, arrays expandable. Values are editable while paused: numbers, and strings
/// with the same length.
private struct BasicVariables: View {
    let model: BasicViewModel
    private static let valueWidth: CGFloat = 300
    /// The AppKit field's own height (it won't shrink below it); the hidden SwiftUI field is shorter
    private static let valueHeight: CGFloat = 24
    @State private var newBreakpoint: Breakpoint?

    var body: some View {
        VStack(alignment: .leading) {
            list
            Text(verbatim: "OPTION BASE \(model.snapshot.optionBase)")
                .foregroundStyle(.secondary)
                .help("OPTION BASE: the lowest index of every array. 0 (the default): DIM A(3) gives A(0) to A(3). "
                      + "1, after the program runs OPTION BASE 1: A(1) to A(3), and A(0) is an error. "
                      + (model.isABasic ? "ABASIC doesn't allocate index 0 then (the word at >F25A)."
                         : model.isBasicII ? "BASIC II doesn't allocate index 0 then: this is read from the arrays, so it shows 0 with none."
                         : "Index 0 is allocated either way, so the memory layout is the same (the byte at >8343)."))
                .padding([.horizontal, .bottom], 6)
        }
    }

    private var list: some View {
        List {
            let scopes = model.snapshot.scopes
            ForEach(scopes) { scope in
                if (scopes.count > 1) {
                    // Extended BASIC: the main program, then each SUB, as in the listing
                    Section(scope.name.map { "SUB \($0)" } ?? "Main program") {
                        OutlineGroup(scope.variables, children: \.elements) { row($0) }
                    }
                } else {
                    OutlineGroup(scope.variables, children: \.elements) { row($0) }
                }
            }
        }
        .sheet(item: $newBreakpoint) { breakpoint in
            BasicBreakpointSheet(breakpoint: breakpoint) { model.addVariableBreakpoint($0) }
        }
    }

    private func row(_ variable: BasicVariable) -> some View {
            HStack {
                Text(verbatim: variable.name).bold()
                    .frame(minWidth: 70, alignment: .leading)
                if (model.isRunning || variable.valueAddress == nil || (variable.isString && variable.stringLength == 0)) {
                    // Plain text over a hidden field of the same size, so rows don't shift on pause/resume
                    // (and an AppKit field updated 20 times a second while running costs far more)
                    HiddenTextFieldSizer(width: Self.valueWidth)
                        .frame(height: Self.valueHeight)
                        .overlay(alignment: .leading) {
                            Text(verbatim: variable.valueText)
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .padding(.leading, 6)   // line up with the field's text inset
                        }
                } else if (variable.isString) {
                    CommitTextField(text: variable.valueText) { model.setString(variable, $0) }
                        .frame(width: Self.valueWidth, height: Self.valueHeight)
                        .help("Same length only: \(variable.stringLength) characters")
                } else {
                    CommitTextField(text: variable.valueText) { model.setNumber(variable, $0) }
                        .frame(width: Self.valueWidth, height: Self.valueHeight)
                }
                Spacer()
            }
            .font(.body.monospaced())
            .contextMenu {
                if (!variable.isFunction) {
                    Button("Break on Write…") {
                        newBreakpoint = Breakpoint(kind: .basicVariable, variable: variable.name, condition: .any)
                    }
                }
            }
    }
}


private struct BasicBreakpointSheet: View {
    @State var breakpoint: Breakpoint
    let onAdd: (Breakpoint) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Break when \(breakpoint.variable ?? "") is written").bold()
            BasicConditionEditor(breakpoint: $breakpoint, isString: breakpoint.variable?.contains("$") == true)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Add") {
                    onAdd(breakpoint)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding()
        .frame(width: 460)      // the range row is about 420
    }
}


/// A BASIC variable breakpoint's condition: the operator, then a value or a range. Also used by
/// the Breakpoints window.
struct BasicConditionEditor: View {
    @Binding var breakpoint: Breakpoint
    let isString: Bool

    var body: some View {
        HStack {
            Picker("", selection: Binding(get: { breakpoint.condition ?? .any }, set: { breakpoint.condition = $0 })) {
                ForEach(BasicCondition.allCases.filter { !isString || $0.takesString }) { condition in
                    Text(condition.label).tag(condition)
                }
            }
            .labelsHidden()
            .fixedSize()
            switch (breakpoint.condition ?? .any) {
            case .any:
                EmptyView()
            case .range:
                TextField("low", value: $breakpoint.low, format: .number)
                    .frame(width: 70)
                bound(Binding(get: { breakpoint.lowInclusive == true }, set: { breakpoint.lowInclusive = $0 }))
                Text("x").fixedSize()
                bound(Binding(get: { breakpoint.highInclusive == true }, set: { breakpoint.highInclusive = $0 }))
                TextField("high", value: $breakpoint.high, format: .number)
                    .frame(width: 70)
            default:
                if (isString) {
                    TextField("text", text: Binding(get: { breakpoint.text ?? "" }, set: { breakpoint.text = $0 }))
                        .frame(width: 120)
                } else {
                    TextField("value", value: $breakpoint.number, format: .number)
                        .frame(width: 90)
                }
            }
        }
        // Its natural width: a narrower sheet squeezed the range's "x" to nothing
        .fixedSize()
    }

    /// < or <= for one end of a range
    private func bound(_ isInclusive: Binding<Bool>) -> some View {
        Picker("", selection: isInclusive) {
            Text("<").tag(false)
            Text("<=").tag(true)
        }
        .labelsHidden()
        .fixedSize()
    }
}


private struct BasicStack: View {
    let model: BasicViewModel

    var body: some View {
        // Always the table, even empty: swapping it for a placeholder flashed as the stack emptied and filled
        Table(model.snapshot.stack) {
            TableColumn("Address") { Text(verbatim: ">" + $0.address.hex()).monospaced() }
                .width(60)
            TableColumn("Kind") { Text(verbatim: $0.kind) }
                .width(70)
            TableColumn("Entry") { Text(verbatim: $0.detail).monospaced() }
        }
    }
}


private struct BasicPointers: View {
    let model: BasicViewModel

    var body: some View {
        Table(model.snapshot.pointers) {
            TableColumn("Pointer") { pointer in
                Text(verbatim: pointer.name).help(pointer.help)
            }
            TableColumn("At") { Text(verbatim: ">" + $0.address.hex()).monospaced() }
                .width(50)
            TableColumn("Value") { Text(verbatim: $0.valueText ?? ">" + $0.value.hex()).monospaced() }
                .width(model.isABasic ? 90 : 50)
        }
        // Every pointer without a scroll bar: the header and each row are 24 pt, plus the table's insets.
        // This also sets the window's minimum height.
        .frame(minHeight: CGFloat(BasicReader.pointerNames.count + 1) * 24 + 16)
    }
}


/// The open files: the PAB list, a table even when empty (see docs/ui.md)
private struct BasicFiles: View {
    let model: BasicViewModel

    var body: some View {
        Table(model.snapshot.pabs) {
            TableColumn("#") { Text("\($0.fileNumber)").monospacedDigit() }
                .width(30)
            TableColumn("File") { Text(verbatim: $0.fileName) }
            TableColumn("Op") { Text(verbatim: ">" + $0.opcode.hex()).monospaced() }
                .width(36)
            TableColumn("Flags") { Text(verbatim: ">" + $0.flags.hex()).monospaced() }
                .width(44)
            TableColumn("Buffer") { Text(verbatim: ">" + $0.buffer.hex()).monospaced() }
                .width(50)
            TableColumn("Rec len") { Text("\($0.recordLength)").monospacedDigit() }
                .width(50)
            TableColumn("Record") { Text("\($0.record)").monospacedDigit() }
                .width(50)
        }
    }
}


/// Extended BASIC's sprites as CALL SPRITE gives them; editable while paused. See docs/ui.md,
/// Values editable while paused: an empty table stays.
private struct BasicSprites: View {
    let model: BasicViewModel
    /// False when MDOS's table of them wasn't found
    private var hasVelocities: Bool { model.snapshot.sprites.allSatisfy { $0.geneve == nil || $0.geneve?.motion != nil } }

    var body: some View {
        Table(model.snapshot.sprites) {
            TableColumn("#") { Text("#\($0.number)").monospacedDigit() }
                .width(36)
            TableColumn("Char") { cell($0, $0.character, \.character) }
                .width(min: 36, ideal: 48, max: 56)
            TableColumn("Color") { cell($0, $0.color, \.color) }
                .width(min: 36, ideal: 48, max: 56)
            TableColumn("Row") { cell($0, $0.row, \.row) }
                .width(min: 36, ideal: 48, max: 56)
            TableColumn("Column") { cell($0, $0.column, \.column) }
                .width(min: 36, ideal: 48, max: 56)
            if (hasVelocities) {
                TableColumn("Row vel") { cell($0, $0.rowVelocity, \.rowVelocity) }
                    .width(min: 36, ideal: 48, max: 56)
                TableColumn("Col vel") { cell($0, $0.columnVelocity, \.columnVelocity) }
                    .width(min: 36, ideal: 48, max: 56)
            }
        }
        .help(model.isABasic ? "Char 0-255, color 1-16 (every row of the sprite; the first row's is shown), row 1-256 (not 214, a deleted sprite), "
                + "column 1-256, or 1-512 in the wide modes, velocities -128 to 127. Sprite 0 is the mouse pointer when the mouse is on"
              : "Char \(model.isBasicII ? "0-255" : "32-143"), color 1-16, row 1-256 (not 193 or 209), column 1-256, velocities -128 to 127, as CALL SPRITE takes them")
    }

    private func cell(_ sprite: BasicSprite, _ value: Int, _ field: WritableKeyPath<BasicSprite.Fields, Int>) -> some View {
        Group {
            if (model.isRunning) {
                // Plain text over a hidden field of the same size, so rows don't shift on pause/resume
                HiddenTextFieldSizer(width: 44)
                    .frame(height: 24)
                    .overlay(alignment: .leading) {
                        Text(verbatim: String(value)).monospacedDigit().padding(.leading, 6)
                    }
            } else {
                CommitTextField(text: String(value)) { model.setSprite(sprite, field, $0) }
                    .frame(width: 44, height: 24)
            }
        }
    }
}


/// The CALL LINK names CALL LOAD put in Extended BASIC's DEF table (32K only).
private struct BasicLinks: View {
    let model: BasicViewModel

    var body: some View {
        Table(model.snapshot.links) {
            TableColumn("Name") { Text(verbatim: $0.name).monospaced() }
            TableColumn("Address") { Text(verbatim: ">" + $0.address.hex()).monospaced() }
                .width(70)
            TableColumn("Entry") { Text(verbatim: ">" + $0.entry.hex()).monospaced() }
                .width(70)
        }
        .help(model.isABasic ? "CALL LINK names, from the DEF table (>2004 up to >DFFF in the assembly program's memory) after CALL INIT and CALL LOAD"
              : "CALL LINK names, from the DEF table (>2004 up to >3FFF) after CALL INIT and CALL LOAD")
    }
}


/// What only ABASIC has: event lines, memory, the last error and the function keys' text.
private struct BasicStatus: View {
    let model: BasicViewModel

    var body: some View {
        List(model.snapshot.status) { group in
            Section(group.name) {
                ForEach(group.rows) { row in
                    HStack(alignment: .firstTextBaseline) {
                        Text(verbatim: row.name).frame(width: 190, alignment: .leading)
                        Text(verbatim: row.value).monospaced().textSelection(.enabled)
                        Spacer(minLength: 0)
                    }
                }
            }
        }
    }
}
