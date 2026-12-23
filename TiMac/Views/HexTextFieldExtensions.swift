//
//  HexTextField.swift
//  TiMac
//
//  Created by Mike Riccio on 1/24/24.
//

import AppKit
import SwiftUI

struct HexTextFieldSizeModifier: ViewModifier {
    var numCharacters: Int

    func body(content: Content) -> some View {
        content
            .font(.body.monospaced())
            .frame(width: 8 * CGFloat(numCharacters) + 9) // horrible hack
            .fixedSize()
    }
}

extension TextField {
    func hexByteSize() -> some View {
        modifier(HexTextFieldSizeModifier(numCharacters: 2))
    }

    func hexWordSize() -> some View {
        modifier(HexTextFieldSizeModifier(numCharacters: 4))
    }
}


// From https://serialcoder.dev/text-tutorials/swift-tutorials/implementing-a-custom-formatter-in-swift/
// and https://github.com/fatbobman/TextFieldFomatAndValidateDemo/blob/main/TextFieldFomatAndValidate/ByPureSwiftUI.swift
// and https://developer.apple.com/library/archive/documentation/Cocoa/Conceptual/DataFormatting/Articles/CreatingACustomFormatter.html#//apple_ref/doc/uid/20000196

class HexWordFormatter: Formatter {
    let hexInvalidCharacterSet = CharacterSet(charactersIn: "0123456789ABCDEFabcdef").inverted
        
    private func isValidHex(_ value: String) -> Bool {
        guard let invalidHexRange = value.rangeOfCharacter(from: hexInvalidCharacterSet) else {
            return true
        }
        return invalidHexRange.isEmpty
    }
    
    override func string(for obj: Any?) -> String? {
        guard let value = obj as? UInt16 else { return nil }
        return String(format:"%04X", value)
    }
    
    override func getObjectValue(_ obj: AutoreleasingUnsafeMutablePointer<AnyObject?>?,
                                 for string: String,
                                 errorDescription error: AutoreleasingUnsafeMutablePointer<NSString?>?) -> Bool {
        if (isValidHex(string)) {
            if let value = UInt(string, radix: 16) {
                let word = UInt16(value & UInt(0xffff))
                obj?.pointee = word as AnyObject
                return true
            }
        }
        return false
    }
}

class HexByteFormatter: Formatter {
    let hexInvalidCharacterSet = CharacterSet(charactersIn: "0123456789ABCDEFabcdef").inverted
        
    private func isValidHex(_ value: String) -> Bool {
        guard let invalidHexRange = value.rangeOfCharacter(from: hexInvalidCharacterSet) else {
            return true
        }
        return invalidHexRange.isEmpty
    }
    
    override func string(for obj: Any?) -> String? {
        guard let value = obj as? UInt8 else { return nil }
        return String(format:"%02X", value)
    }
    
    override func getObjectValue(_ obj: AutoreleasingUnsafeMutablePointer<AnyObject?>?,
                                 for string: String,
                                 errorDescription error: AutoreleasingUnsafeMutablePointer<NSString?>?) -> Bool {
        if (isValidHex(string)) {
            if let value = UInt(string, radix: 16) {
                let word = UInt8(value & UInt(0xff))
                obj?.pointee = word as AnyObject
                return true
            }
        }
        return false
    }
}


/// Hex for `TextField(value:format:)` with an optional binding: empty text is nil.
struct HexFormatStyle<Value: FixedWidthInteger & UnsignedInteger & Codable>: ParseableFormatStyle {
    var digits = 4

    var parseStrategy: Strategy { Strategy() }

    func format(_ value: Value) -> String {
        let s = String(value, radix: 16, uppercase: true)
        return String(repeating: "0", count: max(0, digits - s.count)) + s
    }

    struct Strategy: ParseStrategy {
        func parse(_ value: String) throws -> Value {
            guard let v = Value(value.trimmingCharacters(in: .whitespaces).trimmingPrefix(">"), radix: 16) else {
                throw CocoaError(.formatting)
            }
            return v
        }
    }
}

struct HexTextField_Previews_Container: PreviewProvider {
    struct Container: View {
        @State var word: UInt16 = 0
        @State var byte: UInt8 = 0

        var body: some View {
            VStack(alignment: .leading) {
                TextField("", value: $word, formatter: HexWordFormatter())
                    .hexWordSize()
                    .onSubmit {
                        print("word=\(word.hex())")
                }
                TextField("", value: $byte, formatter: HexByteFormatter())
                    .hexByteSize()
                    .onSubmit {
                        print("byte=\(byte.hex())")
                }
            }
        }
    }
  
    static var previews: some View {
        Container()
    }
}
    


/// Generic types can't have stored statics, so HexField's shared formatters live here.
@MainActor
enum HexFormatters {
    static let byte = HexByteFormatter()
    static let word = HexWordFormatter()
}

/// A hex value that is editable only when `isEditable` is true.
///
/// While the emulator runs, values change many times a second and edits are ignored
/// anyway. A plain `Text` is far cheaper to update than an AppKit-backed `TextField`,
/// which re-formats and re-measures itself on every change. Both states use the same
/// width so the surrounding layout does not shift when the CPU pauses or resumes.
struct HexField<Value: FixedWidthInteger & UnsignedInteger>: View {
    @Binding var value: Value
    let isEditable: Bool
    @FocusState private var isFocused: Bool

    private var digits: Int { Value.bitWidth / 4 }
    // Shared, so the field doesn't get a new formatter (and re-format) on every refresh
    private static var byteFormatter: HexByteFormatter { HexFormatters.byte }
    private static var wordFormatter: HexWordFormatter { HexFormatters.word }

    var body: some View {
        // A focused field keeps showing its own text, not the model's: let go after Return so it
        // shows what the edit actually set (the GPU PC, for one, can differ from what was typed)
        let formatter: Formatter = (digits == 2) ? Self.byteFormatter : Self.wordFormatter
        if isEditable && Automation.isEnabled {
            // Background computer-use sets the value through accessibility, which a SwiftUI
            // TextField shows but never passes to its binding
            CommitTextField(text: hexString) { text in
                let hex = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ">", with: "")
                if let newValue = Value(hex, radix: 16) {
                    value = newValue
                }
            }
                .modifier(HexTextFieldSizeModifier(numCharacters: digits))
        } else if isEditable {
            TextField("", value: $value, formatter: formatter)
                .focused($isFocused)
                .onSubmit { isFocused = false }
                .modifier(HexTextFieldSizeModifier(numCharacters: digits))
        } else {
            // The hidden field keeps the editable size, so layouts don't shift on pause/resume
            HiddenTextFieldSizer(width: 8 * CGFloat(digits) + 9)
                .overlay(alignment: .leading) {
                    Text(verbatim: hexString)
                        .font(.body.monospaced())
                        .padding(.leading, 6)   // line up with the text inset of the editable field (measured)
                }
        }
    }

    private var hexString: String {
        let s = String(value, radix: 16, uppercase: true)
        return String(repeating: "0", count: max(0, digits - s.count)) + s
    }
}


extension NSTextField {
    /// The field's text with its selection replaced by `text`: what an accessibility selected-text
    /// set (computer-use `app_type`) makes it. AppKit puts that text in the field editor only
    /// later, so a field that applies it builds the result itself.
    func replacingSelection(with text: String?) -> String {
        let editor = currentEditor()
        let current = (editor?.string ?? stringValue) as NSString
        let selection = editor?.selectedRange ?? NSRange(location: 0, length: current.length)
        let range = (NSMaxRange(selection) <= current.length) ? selection : NSRange(location: 0, length: current.length)
        return current.replacingCharacters(in: range, with: text ?? "")
    }

    /// Ends the edit on the next run-loop pass, after AppKit's own handling, then applies.
    func afterAccessibilityEdit(_ apply: @escaping () -> Void) {
        DispatchQueue.main.async { [weak self] in
            self?.abortEditing()
            apply()
        }
    }
}


/// A text field that hands its text to `onCommit` when an edit ends (Return or leaving it), or at
/// once when the text is set through accessibility (computer-use `app_type` in the background,
/// which a SwiftUI TextField shows but never passes on). It then shows `text` again, so it always
/// shows what the edit actually set. Used by `HexField` with `-AutomationMenu YES`, and the GPL
/// Explorer's FAC and ARG.
struct CommitTextField: NSViewRepresentable {
    let text: String
    let onCommit: (String) -> Void

    final class Field: NSTextField {
        var onSet: ((String) -> Void)?
        // Overriding replaces AppKit's own handling, so set the text here
        override func setAccessibilityValue(_ newValue: Any?) {
            guard let string = newValue as? String else {
                super.setAccessibilityValue(newValue)
                return
            }
            stringValue = string
            onSet?(string)
        }

        // app_type replaces the selection when the field can take it: apply the result too
        override func setAccessibilitySelectedText(_ text: String?) {
            let string = replacingSelection(with: text)
            super.setAccessibilitySelectedText(text)
            afterAccessibilityEdit { [weak self] in self?.onSet?(string) }
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: CommitTextField
        init(_ parent: CommitTextField) { self.parent = parent }

        func controlTextDidEndEditing(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            parent.onCommit(field.stringValue)
            field.stringValue = parent.text
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> Field {
        let field = Field(string: text)
        field.font = NSFont.monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        field.delegate = context.coordinator
        field.onSet = { [coordinator = context.coordinator, weak field] string in
            coordinator.parent.onCommit(string)
            field?.stringValue = coordinator.parent.text
        }
        return field
    }

    func updateNSView(_ field: Field, context: Context) {
        context.coordinator.parent = self
        if field.currentEditor() == nil && field.stringValue != text {
            field.stringValue = text
        }
    }
}


/// An empty, hidden text field: holds an editable field's size where a `Text` shows the value.
/// A view of its own with only plain values, so SwiftUI skips it on every refresh; inline, the
/// field's AppKit view was updated each time its parent re-rendered.
struct HiddenTextFieldSizer: View {
    let width: CGFloat
    var isPlain = false

    var body: some View {
        let field = TextField("", text: .constant(""))
            .font(.body.monospaced())
        Group {
            if (isPlain) {
                field.textFieldStyle(.plain)
            } else {
                field
            }
        }
        .frame(width: width)
        .fixedSize()
        .hidden()
    }
}


// MARK: - Hex rows: several bytes or words edited in one field

/// Where the characters of a dump row are, to draw its selection and find the byte clicked.
enum HexRowMetrics {
    /// SwiftUI's .body.monospaced() is the 13 pt monospaced system font.
    static let font = NSFont.monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
    static let charWidth = ("0" as NSString).size(withAttributes: [.font: font]).width
    /// A plain text field's text inset (measured).
    static let fieldInset: CGFloat = 2
    /// The ASCII column's mark for a byte that isn't printable, which isn't a monospaced glyph
    static let unprintable: Character = "\u{2727}"
    static let unprintableWidth = ("\u{2727}" as NSString).size(withAttributes: [.font: font]).width

    /// The start and width of each character of an ASCII column.
    static func characterSpans(_ text: String) -> [(x: CGFloat, width: CGFloat)] {
        var x: CGFloat = 0
        return text.map { character in
            let width = (character == unprintable) ? unprintableWidth : charWidth
            defer { x += width }
            return (x, width)
        }
    }

    static var selectionColor: Color { Color(nsColor: .selectedTextBackgroundColor) }

    /// `text` with the bytes in `columns` on the selection color; `pitch` is characters per
    /// byte (3 for "XX ", 1 for ASCII).
    static func highlighted(_ text: String, columns: Range<Int>?, pitch: Int) -> Text {
        guard let columns else { return Text(verbatim: text) }
        var attributed = AttributedString(text)
        let characters = Array(text)
        let lower = min(columns.lowerBound * pitch, characters.count)
        let upper = min(columns.upperBound * pitch - (pitch > 1 ? 1 : 0), characters.count)
        if (lower < upper) {
            let start = attributed.index(attributed.startIndex, offsetByCharacters: lower)
            let end = attributed.index(attributed.startIndex, offsetByCharacters: upper)
            attributed[start..<end].backgroundColor = selectionColor
        }
        return Text(attributed)
    }
}

/// Moves the keyboard between the rows of one hex editor (`HexRowField`). Each editor owns one.
@MainActor
final class HexRowFocus {
    /// Rows that get a field only while edited (the Disk Explorer's sector) have a fixed count and
    /// are opened by `openRow`; otherwise every editable row has a field and the neighbors are those.
    private let rowCount: Int?
    var openRow: ((Int) -> Void)?
    /// A row's bytes (columns) were selected by a click, typing, Tab, or (extending) Shift-click.
    var onSelect: ((_ row: Int, _ columns: Range<Int>, _ extend: Bool) -> Void)?
    /// A Shift-click is being handled: the field's own selection changes aren't reported.
    var isExtending = false
    private var fields: [Int: () -> HexRowTextField?] = [:]
    /// A row asked for before its field exists: focused when it registers. Token -1 is the last.
    private var pending: (row: Int, token: Int)?

    init(rowCount: Int? = nil) {
        self.rowCount = rowCount
    }

    func register(_ field: HexRowTextField) {
        fields[field.row] = { [weak field] in field }
        if let request = pending, request.row == field.row {
            pending = nil
            // After SwiftUI has put the new field in its window
            DispatchQueue.main.async { field.focusToken(request.token) }
        }
    }

    func unregister(_ field: HexRowTextField) {
        if (fields[field.row]?() === field) {
            fields[field.row] = nil
        }
    }

    /// Selects `token` (-1 for the last) in `row`, opening the row first if it has no field.
    func focus(row: Int, token: Int) {
        if let field = fields[row]?() {
            field.focusToken(token)
            return
        }
        // The row being edited goes away when another opens: apply it first
        for field in fields.values.compactMap({ $0() }) where field.currentEditor() != nil {
            field.commitNow()
        }
        pending = (row, token)
        openRow?(row)
    }

    /// The row after (+1) or before (-1) `row` that can be edited, or nil at either end.
    func neighbor(of row: Int, _ direction: Int) -> Int? {
        if let rowCount {
            let next = row + direction
            return (0..<rowCount).contains(next) ? next : nil
        }
        let rows = fields.compactMap { $0.value() != nil ? $0.key : nil }
        return (direction > 0) ? rows.filter { $0 > row }.min() : rows.filter { $0 < row }.max()
    }
}


/// A row of hex bytes or words ("1F 00 FC" or "83E0 0000"), edited a value at a time: a click selects
/// the value under it, typing all its digits selects the next one (on the next row after the last),
/// Tab and Shift-Tab move between values, Return applies, Escape restores. Text is applied to
/// `commit` when the row is left.
struct HexRowField: NSViewRepresentable {
    let hex: String
    let row: Int
    let focus: HexRowFocus
    let commit: (String) -> Void

    func makeNSView(context: Context) -> HexRowTextField {
        let field = HexRowTextField()
        update(field)
        return field
    }

    func updateNSView(_ field: HexRowTextField, context: Context) {
        update(field)
    }

    private func update(_ field: HexRowTextField) {
        field.row = row
        field.focusController = focus
        field.commit = commit
        if (field.originalHex != hex) {
            field.originalHex = hex
            if (field.currentEditor() == nil) {
                field.stringValue = hex
            }
        }
        focus.register(field)
    }

    static func dismantleNSView(_ field: HexRowTextField, coordinator: ()) {
        if (field.currentEditor() != nil) {
            field.commitNow()
        }
        field.focusController?.unregister(field)
    }
}


final class HexRowTextField: NSTextField {
    var row = 0
    weak var focusController: HexRowFocus?
    var commit: (String) -> Void = { _ in }
    /// The row's values as last shown, restored by Escape
    var originalHex = ""
    /// Digits in one value: 2 for bytes, 4 for words
    var digits: Int { originalHex.split(separator: " ").first?.count ?? 2 }

    init() {
        super.init(frame: .zero)
        let cell = HexRowFieldCell(textCell: "")
        cell.isEditable = true
        cell.isSelectable = true
        cell.isScrollable = true
        cell.wraps = false
        cell.usesSingleLineMode = true
        self.cell = cell
        isBordered = false
        isBezeled = false
        drawsBackground = false
        focusRingType = .none
        font = NSFont.monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// The click that starts editing selects all the text: select the value under it instead.
    /// Clicks once editing reach the field editor.
    override func mouseDown(with event: NSEvent) {
        let extend = event.modifierFlags.contains(.shift)
        focusController?.isExtending = extend
        super.mouseDown(with: event)
        defer { focusController?.isExtending = false }
        guard let editor = currentEditor() as? HexRowFieldEditor else { return }
        editor.selectToken(at: editor.characterIndexForInsertion(at: editor.convert(event.locationInWindow, from: nil)))
        focusController?.isExtending = false
        if (extend) {
            reportSelection(extend: true)
        }
    }

    /// Taking the keyboard selects the whole row: not a selection to report (it came before a
    /// Shift-click's mouseDown, and replaced the selection that click extends).
    private var isBecomingFirstResponder = false

    override func becomeFirstResponder() -> Bool {
        isBecomingFirstResponder = true
        defer { isBecomingFirstResponder = false }
        return super.becomeFirstResponder()
    }

    /// Tells the dump which bytes the field editor has selected.
    func reportSelection(extend: Bool) {
        guard !isBecomingFirstResponder, let focusController, !focusController.isExtending,
              let columns = (currentEditor() as? HexRowFieldEditor)?.selectedColumns() else { return }
        focusController.onSelect?(row, columns, extend)
    }

    /// A row set through accessibility (computer-use `app_type` in the background, as the value or
    /// the selected text) is committed at once, as ending an edit commits a typed one. Overriding
    /// the value setter replaces AppKit's own handling.
    override func setAccessibilityValue(_ value: Any?) {
        guard let string = value as? String else {
            super.setAccessibilityValue(value)
            return
        }
        stringValue = string
        commit(string)
    }

    override func setAccessibilitySelectedText(_ text: String?) {
        let string = replacingSelection(with: text)
        super.setAccessibilitySelectedText(text)
        afterAccessibilityEdit { [weak self] in
            self?.stringValue = string
            self?.commit(string)
        }
    }

    override func textDidEndEditing(_ notification: Notification) {
        (currentEditor() as? HexRowFieldEditor)?.normalize()
        super.textDidEndEditing(notification)
        commit(stringValue)
    }

    func commitNow() {
        if let editor = currentEditor() as? HexRowFieldEditor {
            editor.normalize()
            stringValue = editor.string
        }
        // Also when unchanged: the Disk Explorer closes the row. Applying a row again writes nothing.
        commit(stringValue)
    }

    /// Takes the keyboard and selects value `index` (-1 for the last).
    func focusToken(_ index: Int) {
        guard let window else { return }
        if (currentEditor() == nil) {
            window.makeFirstResponder(self)
        }
        (currentEditor() as? HexRowFieldEditor)?.selectToken(index)
    }

    /// Past the first or last value: on to the neighboring row, or stay at the end.
    func leaveRow(_ direction: Int) {
        guard let focusController, let next = focusController.neighbor(of: row, direction) else {
            (currentEditor() as? HexRowFieldEditor)?.selectToken(direction > 0 ? -1 : 0)
            return
        }
        commitNow()
        focusController.focus(row: next, token: (direction > 0) ? 0 : -1)
    }

    /// Escape: back to the row as shown, and stop editing.
    func revert() {
        stringValue = originalHex
        currentEditor()?.string = originalHex
        window?.makeFirstResponder(nil)
    }
}


private final class HexRowFieldCell: NSTextFieldCell {
    private lazy var editor: HexRowFieldEditor = {
        let editor = HexRowFieldEditor()
        editor.isFieldEditor = true
        return editor
    }()

    override func fieldEditor(for controlView: NSView) -> NSTextView? {
        editor.owner = controlView as? HexRowTextField
        return editor
    }
}


/// The text view a `HexRowTextField` is edited in. Values are the text between single spaces.
private final class HexRowFieldEditor: NSTextView {
    weak var owner: HexRowTextField?

    private var digits: Int { owner?.digits ?? 2 }

    /// Each value's range; an emptied value is a zero-length range.
    private func tokenRanges() -> [NSRange] {
        var ranges: [NSRange] = []
        var location = 0
        for part in string.components(separatedBy: " ") {
            let length = (part as NSString).length
            ranges.append(NSRange(location: location, length: length))
            location += length + 1
        }
        return ranges
    }

    /// The value the selection starts in or touches.
    private func tokenIndex(at location: Int) -> Int? {
        tokenRanges().firstIndex { $0.location <= location && location <= NSMaxRange($0) }
    }

    func selectToken(_ index: Int) {
        let ranges = tokenRanges()
        guard !ranges.isEmpty else { return }
        let i = (index < 0) ? ranges.count - 1 : min(index, ranges.count - 1)
        setSelectedRange(ranges[i])
        scrollRangeToVisible(ranges[i])
    }

    /// Pads short values with leading zeros, and gives an emptied one its shown value back, so
    /// every value keeps its place in the row.
    func normalize() {
        let original = (owner?.originalHex ?? "").components(separatedBy: " ")
        let parts = string.components(separatedBy: " ").enumerated().map { (i, part) -> String in
            if (part.isEmpty) {
                return (i < original.count) ? original[i] : String(repeating: "0", count: digits)
            }
            return String(repeating: "0", count: max(0, digits - part.count)) + part
        }
        let normalized = parts.joined(separator: " ")
        guard (normalized != string) else { return }
        let selection = selectedRange()
        replace(NSRange(location: 0, length: (string as NSString).length), with: normalized)
        setSelectedRange(NSRange(location: min(selection.location, (normalized as NSString).length), length: 0))
    }

    private func replace(_ range: NSRange, with text: String) {
        if (shouldChangeText(in: range, replacementString: text)) {
            replaceCharacters(in: range, with: text)
            didChangeText()
        }
    }

    /// Moves to the next (+1) or previous (-1) value, across rows at either end.
    private func move(_ direction: Int) {
        let index = tokenIndex(at: selectedRange().location) ?? 0
        normalize()
        let count = tokenRanges().count
        let next = index + direction
        if (next >= 0 && next < count) {
            selectToken(next)
        } else {
            owner?.leaveRow(direction)
        }
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.shift), let focus = owner?.focusController {
            // Shift-click extends the dump's selection, across rows too
            let isOuter = !focus.isExtending
            focus.isExtending = true
            selectToken(at: characterIndexForInsertion(at: convert(event.locationInWindow, from: nil)))
            if (isOuter) {
                focus.isExtending = false
                owner?.reportSelection(extend: true)
            }
            return
        }
        super.mouseDown(with: event)
        // A click (not a drag) selects the whole value under it
        let selection = selectedRange()
        if (selection.length == 0) {
            selectToken(at: selection.location)
        }
    }

    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
        if (!stillSelecting) {
            owner?.reportSelection(extend: false)
        }
    }

    /// The bytes of the values the selection touches.
    func selectedColumns() -> Range<Int>? {
        let selection = selectedRange()
        let end = max(selection.location, NSMaxRange(selection) - 1)
        guard let first = tokenIndex(at: selection.location), let last = tokenIndex(at: end) else { return nil }
        let bytes = max(1, digits / 2)
        return (first * bytes)..<((max(first, last) + 1) * bytes)
    }

    /// Selects the value at a character position.
    func selectToken(at location: Int) {
        if let index = tokenIndex(at: location) {
            setSelectedRange(tokenRanges()[index])
        }
    }

    override func insertText(_ string: Any, replacementRange: NSRange) {
        let text = (string as? String) ?? (string as? NSAttributedString)?.string ?? ""
        for character in text.uppercased() {
            typeDigit(character)
        }
    }

    private func typeDigit(_ character: Character) {
        guard character.isHexDigit, let index = tokenIndex(at: selectedRange().location) else {
            NSSound.beep()
            return
        }
        let token = tokenRanges()[index]
        var selection = selectedRange()
        // Only within one value
        guard NSMaxRange(selection) <= NSMaxRange(token) else {
            NSSound.beep()
            return
        }
        if (selection.length == 0 && token.length >= digits) {
            // A full value with a caret in it: type over the next digit
            guard selection.location < NSMaxRange(token) else {
                NSSound.beep()
                return
            }
            selection.length = 1
        }
        replace(selection, with: String(character))
        let caret = selection.location + 1
        setSelectedRange(NSRange(location: caret, length: 0))
        let newLength = token.length - selection.length + 1
        if (newLength == digits && caret == token.location + newLength) {
            move(1)
        }
    }

    override func deleteBackward(_ sender: Any?) {
        let selection = selectedRange()
        if (selection.length == 0) {
            // Keep the spaces between values
            guard selection.location > 0 else { return }
            if ((string as NSString).character(at: selection.location - 1) == 0x20) {
                setSelectedRange(NSRange(location: selection.location - 1, length: 0))
                return
            }
        } else if ((string as NSString).substring(with: selection).contains(" ")) {
            NSSound.beep()
            return
        }
        super.deleteBackward(sender)
    }

    override func deleteForward(_ sender: Any?) {
        let selection = selectedRange()
        let length = (string as NSString).length
        if (selection.length == 0) {
            guard selection.location < length else { return }
            if ((string as NSString).character(at: selection.location) == 0x20) {
                setSelectedRange(NSRange(location: selection.location + 1, length: 0))
                return
            }
        } else if ((string as NSString).substring(with: selection).contains(" ")) {
            NSSound.beep()
            return
        }
        super.deleteForward(sender)
    }

    override func insertTab(_ sender: Any?) { move(1) }
    override func insertBacktab(_ sender: Any?) { move(-1) }

    override func insertNewline(_ sender: Any?) {
        normalize()
        window?.makeFirstResponder(nil)
    }

    override func cancelOperation(_ sender: Any?) {
        owner?.revert()
    }
}


extension NSResponder {
    /// A hex row's field editor has the keyboard (the Edit menu acts on the dump, not the text).
    var isHexRowEditor: Bool { self is HexRowFieldEditor }
}


/// The Play and Pause buttons' label: pause.fill is a point narrower and shorter than play.fill, so
/// swapping them moved the buttons beside them and everything under the toolbar on pause and resume
struct RunButtonLabel: View {
    let isPause: Bool

    var body: some View {
        Label {
            Text(isPause ? "Pause" : "Play")
        } icon: {
            Image(systemName: isPause ? "pause.fill" : "play.fill")
                .frame(width: 13, height: 12)
        }
    }
}


/// Secondary text that changes on pause and resume, in the height of its longest wording, so
/// what's below it doesn't move (the paused wording is a line shorter)
struct SteadyCaption: View {
    let text: String
    let longest: String

    var body: some View {
        ZStack(alignment: .topLeading) {
            Text(longest).hidden()
            Text(text)
        }
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}
