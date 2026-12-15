//
//  HexEditCommands.swift
//  TiMac
//
//  The Edit menu for the hex dumps (Memory, GROM, VDP, Module and Disk Explorers): Undo/Redo,
//  Copy/Paste as hex or ASCII, and Find. In other windows, and while a text field such as an
//  address or the Find field has the keyboard, the items do what they always do.
//

import SwiftUI


struct HexEditableKey: FocusedValueKey {
    typealias Value = any HexEditable
}

struct TextFinderKey: FocusedValueKey {
    typealias Value = TextFinder
}

extension FocusedValues {
    /// The dump in the key window
    var hexEditable: (any HexEditable)? {
        get { self[HexEditableKey.self] }
        set { self[HexEditableKey.self] = newValue }
    }
    /// The list or disassembly in the key window that Find searches as text
    var textFinder: TextFinder? {
        get { self[TextFinderKey.self] }
        set { self[TextFinderKey.self] = newValue }
    }
}


struct HexEditCommands: Commands {
    @FocusedValue(\.hexEditable) private var dump
    @FocusedValue(\.textFinder) private var finder

    var body: some Commands {
        CommandGroup(replacing: .undoRedo) {
            Button(dump?.hexEdit.undoName.map { $0.isEmpty ? "Undo" : "Undo \($0)" } ?? "Undo") {
                route("undo:", ending: true, preferDump: dump?.hexEdit.undoName != nil) { $0.undo() }
            }
            .keyboardShortcut("z")
            Button(dump?.hexEdit.redoName.map { $0.isEmpty ? "Redo" : "Redo \($0)" } ?? "Redo") {
                route("redo:", ending: true, preferDump: dump?.hexEdit.redoName != nil) { $0.redo() }
            }
            .keyboardShortcut("z", modifiers: [.command, .shift])
        }
        CommandGroup(replacing: .pasteboard) {
            Button("Cut") { NSApp.sendAction(#selector(NSText.cut(_:)), to: nil, from: nil) }
                .keyboardShortcut("x")
            Button(dump == nil ? "Copy" : "Copy Hex") {
                route("copy:", ending: false) { $0.copy(ascii: false) }
            }
            .keyboardShortcut("c")
            Button("Copy ASCII") {
                route(nil, ending: false) { $0.copy(ascii: true) }
            }
            .keyboardShortcut("c", modifiers: [.command, .option])
            .disabled(dump == nil)
            Button(dump == nil ? "Paste" : "Paste Hex") {
                route("paste:", ending: true) { $0.paste(ascii: false) }
            }
            .keyboardShortcut("v")
            Button("Paste ASCII") {
                route(nil, ending: true) { $0.paste(ascii: true) }
            }
            .keyboardShortcut("v", modifiers: [.command, .option])
            .disabled(dump == nil)
            Button("Delete") { NSApp.sendAction(#selector(NSText.delete(_:)), to: nil, from: nil) }
            Button("Select All") { NSApp.sendAction(#selector(NSStandardKeyBindingResponding.selectAll(_:)), to: nil, from: nil) }
                .keyboardShortcut("a")
        }
        CommandGroup(replacing: .textEditing) {
            // A list or disassembly shown (finder) is searched as text, by either Find item
            Menu("Find") {
                Button(finder == nil ? "Find Hex…" : "Find…") { openFind(.hex) }
                    .keyboardShortcut("f")
                Button("Find ASCII…") { openFind(.ascii) }
                    .keyboardShortcut("f", modifiers: [.command, .option])
                Button("Find Next") { findAgain(forward: true) }
                    .keyboardShortcut("g")
                Button("Find Previous") { findAgain(forward: false) }
                    .keyboardShortcut("g", modifiers: [.command, .shift])
            }
            .disabled(dump == nil && finder == nil)
        }
    }

    /// Acts on the dump, unless a text field (not a hex row) has the keyboard and there's a
    /// standard `action`, or the key window has no dump: then sends the standard action. `ending` first applies a row being typed in,
    /// so the change is in place (and undoable) before the command.
    /// `preferDump`: act on the dump even from a text field (Undo after Replace in the Find bar).
    private func route(_ action: String?, ending: Bool, preferDump: Bool = false, _ perform: (any HexEditable) -> Void) {
        let responder = NSApp.keyWindow?.firstResponder
        // Commands with no standard action (Find Next, the ASCII ones) always act on the dump
        let textHasKeyboard = (action != nil) && !preferDump && (responder is NSText) && !(responder?.isHexRowEditor ?? false)
        guard let dump, !textHasKeyboard else {
            if let action {
                NSApp.sendAction(Selector((action)), to: nil, from: nil)
            }
            return
        }
        if (ending && (responder?.isHexRowEditor ?? false)) {
            NSApp.keyWindow?.makeFirstResponder(nil)
        }
        perform(dump)
    }

    private func findAgain(forward: Bool) {
        if let finder {
            finder.find(forward: forward)
        } else {
            route(nil, ending: true) { forward ? $0.findNext() : $0.findPrevious() }
        }
    }

    private func openFind(_ mode: HexEditState.Mode) {
        if let finder {
            finder.open()
            return
        }
        guard let state = dump?.hexEdit else { return }
        state.mode = mode
        state.isFindShown = true
        state.findFocusRequest += 1
    }
}


/// Find and Replace above a dump's rows, while open. Reads only its own state and whether the
/// CPU runs, so the dump's 20 Hz refresh doesn't redraw it.
struct HexFindBar: View {
    let dump: any HexEditable
    @Bindable var state: HexEditState
    private let cpu = AppModel.shared.cpuViewModel
    @FocusState private var isFindFocused: Bool

    init(dump: any HexEditable) {
        self.dump = dump
        self.state = dump.hexEdit
    }

    var body: some View {
        if (state.isFindShown) {
            Grid(alignment: .leading, horizontalSpacing: 6, verticalSpacing: 4) {
                GridRow {
                    Picker("", selection: $state.mode) {
                        Text("Hex").tag(HexEditState.Mode.hex)
                        Text("ASCII").tag(HexEditState.Mode.ascii)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    TextField(state.mode == .hex ? "Hex bytes" : "Text", text: $state.findText)
                        .monospaced()
                        .focused($isFindFocused)
                        .frame(width: 200)
                        .onSubmit { dump.findNext() }
                        .onExitCommand { state.isFindShown = false }
                    HStack(spacing: 4) {
                        Button {
                            dump.findPrevious()
                        } label: {
                            Image(systemName: "chevron.left")
                        }
                        .help("Find Previous (⇧⌘G)")
                        Button {
                            dump.findNext()
                        } label: {
                            Image(systemName: "chevron.right")
                        }
                        .help("Find Next (⌘G)")
                        Button("Done") {
                            state.isFindShown = false
                        }
                    }
                }
                GridRow {
                    FindMessage(text: state.message)
                    if (dump.isHexWritable) {
                        TextField(state.mode == .hex ? "Hex bytes" : "Text", text: $state.replaceText)
                            .monospaced()
                            .frame(width: 200)
                            .onExitCommand { state.isFindShown = false }
                        HStack(spacing: 4) {
                            Button("Replace") { dump.replace() }
                            Button("Replace All") { dump.replaceAll() }
                        }
                        .disabled(cpu.isRunning || dump.replacement == nil)
                        .help(cpu.isRunning ? "Pause the CPU to replace"
                              : "Replaces bytes of the same length: \(state.mode == .hex ? "as many hex bytes" : "as many characters") as Find")
                    }
                }
            }
            .font(.body)
            // Once the field is in the window: set at once, the focus was dropped
            .onAppear { DispatchQueue.main.async { isFindFocused = true } }
            .onChange(of: state.findFocusRequest) { isFindFocused = true }
            .onChange(of: state.findText) { state.message = "" }
            .onChange(of: state.mode) { state.message = "" }
            // Hex: digits only, in capitals (put right after each keystroke, so the field shows it)
            .onChange(of: state.hexFindText) { _, text in state.hexFindText = HexBytes.hexDigits(text) }
            .onChange(of: state.hexReplaceText) { _, text in state.hexReplaceText = HexBytes.hexDigits(text) }
        }
    }
}


/// The Find bar's message; a wrap is shown in the accent color, so it's noticed.
private struct FindMessage: View {
    let text: String

    var body: some View {
        Text(verbatim: text)
            .font(.caption)
            .foregroundStyle(text.hasPrefix("Wrapped") ? Color.accentColor : Color.secondary)
    }
}


/// Find above a list or disassembly, while open.
struct TextFindBar: View {
    @Bindable var finder: TextFinder
    @FocusState private var isFindFocused: Bool

    var body: some View {
        if (finder.isShown) {
            HStack(spacing: 6) {
                TextField("Text", text: $finder.text)
                    .focused($isFindFocused)
                    .frame(width: 200)
                    .onSubmit { finder.find(forward: true) }
                    .onExitCommand { finder.isShown = false }
                Button {
                    finder.find(forward: false)
                } label: {
                    Image(systemName: "chevron.left")
                }
                .help("Find Previous (⇧⌘G)")
                Button {
                    finder.find(forward: true)
                } label: {
                    Image(systemName: "chevron.right")
                }
                .help("Find Next (⌘G)")
                Button("Done") {
                    finder.isShown = false
                }
                FindMessage(text: finder.message)
                Spacer()
            }
            .font(.body)
            .onAppear { DispatchQueue.main.async { isFindFocused = true } }
            .onChange(of: finder.focusRequest) { isFindFocused = true }
            .onChange(of: finder.text) { finder.message = "" }
        }
    }
}


extension View {
    /// Text Find for a list: the bar above it, and the Find menu while it's in the key window.
    /// `lines` are what each row reads as, in order.
    /// Scrolls the list to the line found (by its id).
    func textFind(_ finder: TextFinder, lines: @escaping @MainActor () -> [TextFinder.Line]) -> some View {
        ScrollViewReader { proxy in
            VStack(alignment: .leading, spacing: 6) {
                TextFindBar(finder: finder)
                self
            }
            .onChange(of: finder.found) { _, found in
                if let found {
                    withAnimation { proxy.scrollTo(found, anchor: .center) }
                }
            }
        }
        .focusedSceneValue(\.textFinder, finder)
        .onAppear { finder.lines = lines }
    }
}
