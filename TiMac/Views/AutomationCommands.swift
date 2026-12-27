//
//  AutomationCommands.swift
//  TiMac
//
//  Launched with `--args -AutomationMenu YES`, the app adds an Automation menu and swaps its
//  pop-up and context menus for controls that background computer-use tools can click (they
//  refuse anything that opens a menu, since that brings the app to the front). See docs/automation.md.
//

import SwiftUI

enum Automation {   // its state is used on the main thread
    static let isEnabled = UserDefaults.standard.bool(forKey: "AutomationMenu")

    /// The last alert or panel stand-in, shown in the State panel (the tools can't click an alert)
    static var lastMessage = ""
    /// A folder opened with `open -a` (which grants the sandbox access); file panels use it
    static var folder: URL?
    /// Typed in the State panel: the file names (comma-separated) a file panel picks in `folder`
    static var fileNames = ""

    /// Keeps the message for the State panel and MCP server, and under automation writes it to stderr
    static func report(_ message: String) {
        lastMessage = message
        guard isEnabled else { return }
        FileHandle.standardError.write(Data("Automation: \(message)\n".utf8))
    }

    /// Shows an informational or error alert, or under automation reports it instead
    static func show(_ alert: NSAlert) {
        guard isEnabled else {
            alert.runModal()
            return
        }
        report(alert.informativeText.isEmpty ? alert.messageText : "\(alert.messageText) \(alert.informativeText)")
    }

    /// Runs an Open or Save panel and returns what was chosen (empty if cancelled). Under automation
    /// it doesn't open: it picks the State panel's file names in `folder` (or a save panel's default
    /// name, or the folder itself for a folder chooser).
    static func run(_ panel: NSSavePanel) -> [URL] {
        guard isEnabled else {
            guard panel.runModal() == .OK else { return [] }
            return (panel as? NSOpenPanel)?.urls ?? [panel.url].compactMap { $0 }
        }
        let title = panel.title.flatMap { $0.isEmpty ? nil : $0 } ?? "Choose Folder"
        guard let folder else {
            report("\(title): open a folder first, with open -a TiMac <folder>")
            return []
        }
        var names = fileNames.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if names.isEmpty && !(panel is NSOpenPanel) {
            names = [panel.nameFieldStringValue]
        }
        let urls = names.isEmpty ? [folder] : names.map { folder.appendingPathComponent($0) }
        report("\(title): " + urls.map(\.path).joined(separator: ", "))
        return urls
    }
}

extension View {
    /// Under automation a pop-up picker becomes a radio group, which background clicks reach.
    @ViewBuilder func automationPickerStyle() -> some View {
        if (Automation.isEnabled) {
            pickerStyle(.radioGroup)
        } else {
            self
        }
    }
}

struct AutomationCommands: Commands {
    var body: some Commands {
        if (Automation.isEnabled) {
            CommandMenu("Automation") {
                Button("Show State") {
                    AutomationStatePanel.show()
                }
                Divider()
                ForEach(0..<GameControllerJoysticks.joystickCount, id: \.self) { joystick in
                    Menu("Joystick \(joystick + 1)") {
                        ForEach(Array(GameControllerJoysticks.rowNames.enumerated()), id: \.offset) { row, name in
                            Button("Hold \(name)") { GameControllerJoysticks.shared.setHeld(joystick: joystick, row: row, true) }
                            Button("Release \(name)") { GameControllerJoysticks.shared.setHeld(joystick: joystick, row: row, false) }
                        }
                    }
                }
                Button("Release Joysticks") {
                    GameControllerJoysticks.shared.releaseHeld()
                }
            }
        }
    }
}


/// A floating panel of emulator state, refreshed twice a second, that a background
/// screenshot can read. A panel, not a Window scene, so it stays out of the Window menu.
@MainActor
enum AutomationStatePanel {
    private static var panel: NSPanel?

    static func show() {
        if (panel == nil) {
            let newPanel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 620, height: 340),
                                   styleMask: [.titled, .closable, .resizable, .utilityWindow], backing: .buffered, defer: false)
            newPanel.title = "Automation State"
            newPanel.isReleasedWhenClosed = false
            newPanel.hidesOnDeactivate = false
            newPanel.isExcludedFromWindowsMenu = true
            newPanel.contentView = NSHostingView(rootView: AutomationStateView())
            newPanel.center()
            panel = newPanel
        }
        panel?.orderFront(nil)
    }
}

/// A text field whose value, when set through accessibility (computer-use `app_type` in the
/// background), reaches its binding. SwiftUI's TextField only sees typed keys.
private struct AccessibleTextField: NSViewRepresentable {
    let placeholder: String
    @Binding var text: String

    final class Field: NSTextField {
        var onSet: ((String) -> Void)?
        // Overriding replaces AppKit's own handling, so set the text here
        override func setAccessibilityValue(_ value: Any?) {
            guard let string = value as? String else {
                super.setAccessibilityValue(value)
                return
            }
            stringValue = string
            onSet?(string)
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var text: Binding<String>
        init(_ text: Binding<String>) { self.text = text }
        func controlTextDidChange(_ notification: Notification) {
            if let field = notification.object as? NSTextField {
                text.wrappedValue = field.stringValue
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator($text) }

    func makeNSView(context: Context) -> Field {
        let field = Field(string: text)
        field.placeholderString = placeholder
        field.delegate = context.coordinator
        field.onSet = { [coordinator = context.coordinator] in coordinator.text.wrappedValue = $0 }
        return field
    }

    func updateNSView(_ field: Field, context: Context) {
        context.coordinator.text = $text
        if field.stringValue != text {
            field.stringValue = text
        }
    }
}

struct AutomationStateView: View {
    @State private var watchText = "8300"
    @State private var fileNames = Automation.fileNames

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Watch address (hex):")
                AccessibleTextField(placeholder: "8300", text: $watchText)
                    .frame(width: 80)
                Text("File names:")
                AccessibleTextField(placeholder: "for Open/Save, in the folder", text: $fileNames)
                    .onChange(of: fileNames) { Automation.fileNames = fileNames }
            }
            TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                Text(verbatim: Self.stateText(watch: UInt16(watchText.trimmingCharacters(in: .whitespaces), radix: 16)))
                    .font(.system(.body, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .padding()
        .frame(minWidth: 480, minHeight: 280)
    }

    private static var lastScanCount = 0
    private static var lastScanTime: UInt64 = 0  // not now(): a lazy static set after the caller's now would underflow

    /// Keyboard scan passes a second since the last refresh: steady while a prompt waits for keys
    private static func scanRate() -> Int {
        let count = KeyboardMatrix.shared.scanPassCount
        let now = DispatchTime.now().uptimeNanoseconds
        let rate = (count - lastScanCount) * 1_000_000_000 / Int(max(now &- lastScanTime, 1))
        lastScanCount = count
        lastScanTime = now
        return rate
    }

    private static func hex(_ value: some BinaryInteger, _ digits: Int) -> String {
        let text = String(value, radix: 16, uppercase: true)
        return ">" + String(repeating: "0", count: max(0, digits - text.count)) + text
    }

    static func stateText(watch: UInt16?) -> String {
        let cpu = TMS9900CPU.shared
        var lines: [String] = []
        cpu.lock.withLock {
            let memory = cpu.memory
            lines.append("Running \(cpu.isRunning)  Idle \(cpu.isIdling)  Turbo \(cpu.turboMode)  Speed \(SettingsModel.getCPUSpeed().title)  Pasting \(TextPaster.shared.isPasting)  Single-step board \(cpu.singleStepBoard)")
            lines.append("Keyboard scans/s \(scanRate()) (steady at a prompt, 0 while busy)")
            let symbols = SymbolTable.current
            lines.append("PC \(hex(cpu.pc, 4))\(symbols.location(cpu.pc).map { " (\($0))" } ?? "")  WP \(hex(cpu.wp, 4))  ST \(hex(cpu.st.getRawBits(), 4))")
            if let instruction = cpu.currentInstruction {
                lines.append("Instruction \(hex(instruction.address, 4))\(symbols.location(instruction.address).map { " (\($0))" } ?? "")  \(instruction.symbolicDescription)")
            }
            if let source = symbols.sourceLine(at: cpu.instrPC, read: { memory.readByte($0, ignoreSideEffects: true) }) {
                lines.append("Source \(source.text)")
            }
            let registers = (0..<16).map { hex(cpu.readRegister(UInt($0), instruction: nil, ignoreSideEffects: true), 4) }
            lines.append("R0-R7  " + registers[0..<8].joined(separator: " "))
            lines.append("R8-R15 " + registers[8..<16].joined(separator: " "))
            if let board = memory.board { lines += board.stateLines }
            if (memory.hexbusInterface.isEnabled) { lines.append(memory.hx5102.stateDescription) }
            // The console ISR counts VDP interrupts here: 60 a second (50 at 50 Hz) when interrupts arrive
            // GPL: the instruction about to be fetched (paused at >0078) or in progress
            let gplPC = cpu.gplInstructionAddress.map { hex($0, 4) + (BreakpointKind.gplPC.location($0).map { " (\($0))" } ?? "") } ?? "none"
            lines.append("GPL PC \(gplPC)  at fetch \(cpu.isAtGPLFetch)  STATUS \(hex(memory.readByte(GPL.status, ignoreSideEffects: true), 2))  "
                         + "DATSTK \(hex(memory.readByte(GPL.dataStackPointer, ignoreSideEffects: true), 2))  "
                         + "SUBSTK \(hex(memory.readByte(GPL.subroutineStackPointer, ignoreSideEffects: true), 2))")
            if let source = cpu.gplInstructionAddress.flatMap({ SymbolTable.currentGPL.sourceLine(at: $0, read: { memory.gromMemory.getByte($0) }) }) {
                lines.append("GPL source \(source.text)")
            }
            // TI BASIC or Extended BASIC: the program line being run, and whether paused where the ROM starts it
            if (MemoryBus.shared.geneve?.isNativeMode == true) {
                // The Geneve's ABASIC, with its task and where in the line it's paused
                if let reader = cpu.currentABasicReader() {
                    lines.append("BASIC (ABASIC, task >\(UInt8(reader.task).hex())) line \(reader.currentLine.map(String.init) ?? "none")  running \(reader.isProgramRunning)  "
                                 + "at line start \(reader.hook == .lineStart)  at statement \(reader.hook == .statement)  at line done \(reader.hook == .lineDone)")
                    if let line = reader.lines().first(where: { $0.number == reader.currentLine }), let range = reader.statementRange(in: line.text) {
                        lines.append("Statement: \(String(Array(line.text)[range]))")
                    }
                }
            } else {
                let dialect = BasicDialect.active(pc: cpu.pc)
                let basic = BasicMemory.live(dialect)
                let basicRunning = BasicReader.isProgramRunning(dialect, basic, pc: cpu.pc)
                let basicLine = (basicRunning ? BasicReader.currentLineNumber(dialect, basic) : nil).map(String.init) ?? "none"
                lines.append("BASIC (\(dialect.name)) line \(basicLine)  running \(basicRunning)  "
                             + "at line start \(dialect.lineStart != nil && cpu.pc == dialect.lineStart)  "
                             + "at line done \(dialect.lineDone != nil && cpu.pc == dialect.lineDone)")
            }
            if let hit = Breakpoints.shared.lastHit {
                lines.append("Breakpoint hit: \(hit.description)")
            }
            lines.append("VDP interrupt count >8379: \(memory.readByte(0x8379, ignoreSideEffects: true))")
            let vdp = VDP.current
            lines.append("VDP \(vdp.chipName)  status \(hex(vdp.statusRegister, 2))  regs " + vdp.registers.prefix(8).map { hex($0, 2) }.joined(separator: " "))
            if let v9938 = vdp.v9938State {
                lines.append("V9938 \(v9938.registers.modeName)  R#8-R#23 " + v9938.registers.bytes[8..<24].map { hex($0, 2) }.joined(separator: " ")
                             + "  S#0-S#9 " + v9938.status.map { hex($0, 2) }.joined(separator: " "))
            }
            if let watch {
                for line in 0..<2 {
                    let start = watch &+ UInt16(line * 16)
                    let bytes = (0..<16).map { hex(memory.readByte(start &+ UInt16($0), ignoreSideEffects: true), 2).dropFirst() }
                    lines.append("\(hex(start, 4)): " + bytes.joined(separator: " "))
                }
            }
        }
        let joysticks = GameControllerJoysticks.shared
        let held = (0..<GameControllerJoysticks.joystickCount).map { joystick in
            "J\(joystick + 1) " + GameControllerJoysticks.rowNames.enumerated()
                .filter { joysticks.isHeld(joystick: joystick, row: $0.offset) }.map(\.element).joined(separator: "+")
        }
        lines.append("Held: " + held.joined(separator: "  "))
        let tapes = TapeDecksModel.shared
        lines.append((0..<CassettePort.driveCount).map { index in
            let deck = tapes.decks[index]
            return "\(TapeDecksModel.deckNames[index]) \(deck.name ?? "empty")" + (deck.name == nil ? "" : " \(deck.statusText)")
        }.joined(separator: "  "))
        lines.append("Folder: " + (Automation.folder?.path ?? "none (open -a TiMac <folder>)"))
        lines.append("Last message: " + Automation.lastMessage)
        if let mdos = TMS9900CPU.shared.synchronized({ TMS9900CPU.shared.mdosReader.map { ($0.tasks, $0.pageCounts) } }) {
            lines.append("MDOS task \(mdos.0.first(where: \.isCurrent)?.displayName ?? "none") of \(mdos.0.count)  \(mdos.1.free) of \(mdos.1.total) pages free")
        }
        return lines.joined(separator: "\n")
    }
}
