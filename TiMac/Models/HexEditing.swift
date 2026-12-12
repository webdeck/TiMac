//
//  HexEditing.swift
//  TiMac
//
//  Find and replace, copy and paste, and undo for the hex dumps (Memory, GROM, VDP, Module and
//  Disk Explorers). Each dump's model says how to read and write its bytes (`HexEditable`); the
//  rest is written once here. Positions count bytes from the start of the dump's whole space:
//  the CPU, VRAM or GROM address space, the SAMS card, the module bank, or the disk.
//

import AppKit
import SwiftUI


/// The Find bar's state, and the undo history, of one dump.
@MainActor
@Observable
final class HexEditState {
    enum Mode: Hashable {
        case hex
        case ascii
    }

    var isFindShown = false
    var mode: Mode = .hex
    /// Each mode remembers its own find and replace text
    var hexFindText = ""
    var asciiFindText = ""
    var hexReplaceText = ""
    var asciiReplaceText = ""
    var findText: String {
        get { mode == .hex ? hexFindText : asciiFindText }
        set { if (mode == .hex) { hexFindText = newValue } else { asciiFindText = newValue } }
    }
    var replaceText: String {
        get { mode == .hex ? hexReplaceText : asciiReplaceText }
        set { if (mode == .hex) { hexReplaceText = newValue } else { asciiReplaceText = newValue } }
    }
    /// "Not found", that the search wrapped, or how many were replaced
    var message = ""
    /// Bumped to put the keyboard in the Find field
    var findFocusRequest = 0

    /// Mirrors the undo manager, so the Edit menu updates
    private(set) var undoName: String? = nil
    private(set) var redoName: String? = nil

    @ObservationIgnored let undoManager = UndoManager()
    /// `TMS9900CPU.resumeCount` when the history was last added to
    @ObservationIgnored var resumeCount = 0
    /// The selection a Shift-click extends from
    @ObservationIgnored var anchor: Range<Int>? = nil

    init() {
        // The menu titles follow the history once each change is complete (undo and redo
        // groups close after the calls that make them return)
        let names: [Notification.Name] = [.NSUndoManagerCheckpoint, .NSUndoManagerDidUndoChange,
                                          .NSUndoManagerDidRedoChange, .NSUndoManagerDidCloseUndoGroup]
        for name in names {
            NotificationCenter.default.addObserver(forName: name, object: undoManager, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.syncUndo() }
            }
        }
    }

    /// Drops the history once the CPU has run since it was made (the program may have changed
    /// those bytes since).
    func expireUndo() {
        let current = TMS9900CPU.shared.resumeCount
        if (resumeCount != current) {
            resumeCount = current
            undoManager.removeAllActions()
        }
        syncUndo()
    }

    func clearUndo() {
        undoManager.removeAllActions()
        syncUndo()
    }

    func syncUndo() {
        let isCurrent = (resumeCount == TMS9900CPU.shared.resumeCount)
        let undo = (isCurrent && undoManager.canUndo) ? undoManager.undoActionName : nil
        let redo = (isCurrent && undoManager.canRedo) ? undoManager.redoActionName : nil
        if (undoName != undo) { undoName = undo }
        if (redoName != redo) { redoName = redo }
    }
}


/// What Find says when it went past the end (or start) and came round.
enum FindWrap {
    static func message(forward: Bool) -> String {
        forward ? "Wrapped to the start." : "Wrapped to the end."
    }
}


/// Find in a list or a disassembly: text in any case, a line at a time. The line found is
/// highlighted and scrolled to by the list's view.
@MainActor
@Observable
final class TextFinder {
    typealias Line = (id: AnyHashable, text: String)

    var isShown = false
    var text = ""
    var message = ""
    /// Bumped to put the keyboard in the Find field
    var focusRequest = 0
    /// The line found
    var found: AnyHashable? = nil
    /// The lines searched, in order; set by the list's view
    @ObservationIgnored var lines: @MainActor () -> [Line] = { [] }
    /// Searches in place of `lines` (a disassembly, past the lines shown): the line found, and
    /// whether the search wrapped
    @ObservationIgnored var search: (@MainActor (_ text: String, _ forward: Bool) -> (found: AnyHashable, wrapped: Bool)?)? = nil

    func open() {
        isShown = true
        focusRequest += 1
    }

    /// A table's selection: shows the line found, and a click is where the next Find starts.
    func selection<ID: Hashable>(_ type: ID.Type) -> Binding<ID?> {
        Binding(get: { self.found as? ID }, set: { self.found = $0.map { AnyHashable($0) } })
    }

    func find(forward: Bool) {
        guard !text.isEmpty else {
            message = "Type text to find."
            NSSound.beep()
            return
        }
        guard let result = search?(text, forward) ?? Self.search(lines(), for: text, from: found, forward: forward) else {
            message = "Not found."
            NSSound.beep()
            return
        }
        found = result.found
        message = result.wrapped ? FindWrap.message(forward: forward) : ""
    }

    /// The next (or previous) line holding `text` after the line `current`, wrapping round.
    static func search(_ lines: [Line], for text: String, from current: AnyHashable?, forward: Bool) -> (found: AnyHashable, wrapped: Bool)? {
        let count = lines.count
        let index = current.flatMap { id in lines.firstIndex { $0.id == id } }
        let start = forward ? (index.map { $0 + 1 } ?? 0) : (index ?? count)
        let first = forward ? Array(start..<count) : Array((0..<start).reversed())
        let second = forward ? Array(0..<start) : Array((start..<count).reversed())
        for (order, wrapped) in [(first, false), (second, true)] {
            if let i = order.first(where: { lines[$0].text.localizedCaseInsensitiveContains(text) }) {
                return (lines[i].id, wrapped)
            }
        }
        return nil
    }
}


/// A hex dump whose bytes can be searched, copied, pasted and undone.
@MainActor
protocol HexEditable: AnyObject {
    var hexEdit: HexEditState { get }
    /// The bytes selected, by position; drawn in the rows.
    var selection: Range<Int>? { get set }
    /// Bytes in the dump's whole space
    var hexSpaceSize: Int { get }
    /// The position of the first byte shown, where a search without a selection starts
    var hexViewStart: Int { get }
    /// The position of a byte in a row shown, or nil past the end of the space.
    func hexPosition(row: Int, column: Int) -> Int?
    func readBytes(_ range: Range<Int>) -> [UInt8]
    /// Writes while the CPU is paused, leaving bytes that can't be edited as they were. False
    /// when nothing could be written (a write-protected disk).
    func writeBytes(_ position: Int, _ bytes: [UInt8]) -> Bool
    /// Shows the rows holding `position` (in hex, not the disassembly).
    func revealHex(_ position: Int)
    /// False for a dump that is only read (the Track tab): no Replace, no Paste
    var isHexWritable: Bool { get }
}


extension NSPasteboard.PasteboardType {
    /// Bytes copied as ASCII, exactly (the string can't carry every byte through every app)
    static let tiBytes = NSPasteboard.PasteboardType("com.webdeck.TiMac.bytes")
}


extension HexEditable {
    var isPaused: Bool { !TMS9900CPU.shared.isRunning }
    var isHexWritable: Bool { true }

    // MARK: Selection

    /// Selects bytes in a row shown; Shift extends the selection from where it began.
    func selectInRow(_ row: Int, columns: Range<Int>, extend: Bool) {
        guard let first = hexPosition(row: row, column: columns.lowerBound),
              let last = hexPosition(row: row, column: columns.upperBound - 1) else { return }
        let range = first..<(last + 1)
        if extend, let anchor = hexEdit.anchor ?? selection {
            setSelection(min(anchor.lowerBound, range.lowerBound)..<max(anchor.upperBound, range.upperBound))
        } else {
            hexEdit.anchor = range
            setSelection(range)
        }
    }

    private func setSelection(_ range: Range<Int>?) {
        if (selection != range) {
            selection = range
        }
    }

    /// Selects and shows bytes found, pasted, replaced or undone.
    private func show(_ range: Range<Int>) {
        hexEdit.anchor = range
        setSelection(range)
        revealHex(range.lowerBound)
    }

    /// The selected columns of a row starting at `rowStart` (for drawing).
    func selectedColumns(rowStart: Int, count: Int) -> Range<Int>? {
        guard let selection else { return nil }
        let lower = max(selection.lowerBound, rowStart)
        let upper = min(selection.upperBound, rowStart + count)
        return (lower < upper) ? (lower - rowStart)..<(upper - rowStart) : nil
    }

    // MARK: Writing, with undo

    /// Writes bytes at a position (CPU paused) as one undoable change, and selects them (not
    /// for a typed row, whose field keeps its own selection).
    @discardableResult
    func apply(_ position: Int, _ newBytes: [UInt8], actionName: String, select: Bool = true) -> Bool {
        guard isPaused, position >= 0, position < hexSpaceSize, !newBytes.isEmpty else { return false }
        hexEdit.expireUndo()
        let bytes = Array(newBytes.prefix(hexSpaceSize - position))
        guard exchange(position, bytes, actionName: actionName) else { return false }
        if (select) {
            show(position..<(position + bytes.count))
        }
        return true
    }

    /// Writes `bytes`, registering the bytes they replace as the undo (and so redo, symmetrically).
    private func exchange(_ position: Int, _ bytes: [UInt8], actionName: String) -> Bool {
        let range = position..<(position + bytes.count)
        let old = readBytes(range)
        guard old != bytes else { return true }
        guard writeBytes(position, bytes) else { return false }
        let undoManager = hexEdit.undoManager
        undoManager.registerUndo(withTarget: self) { target in
            MainActor.assumeIsolated {
                guard target.isPaused else { return }
                _ = target.exchange(position, old, actionName: actionName)
                target.show(range)
            }
        }
        undoManager.setActionName(actionName)
        hexEdit.resumeCount = TMS9900CPU.shared.resumeCount
        hexEdit.syncUndo()
        return true
    }

    func undo() {
        hexEdit.expireUndo()
        guard isPaused, hexEdit.undoManager.canUndo else { return NSSound.beep() }
        hexEdit.undoManager.undo()
        hexEdit.syncUndo()
    }

    func redo() {
        hexEdit.expireUndo()
        guard isPaused, hexEdit.undoManager.canRedo else { return NSSound.beep() }
        hexEdit.undoManager.redo()
        hexEdit.syncUndo()
    }

    /// The dump now shows something else (another disk, cartridge or source): its history and
    /// selection no longer apply.
    func resetHexEditing() {
        hexEdit.clearUndo()
        hexEdit.anchor = nil
        setSelection(nil)
    }

    // MARK: Find and replace

    private func pattern(_ text: String, mode: HexEditState.Mode) -> [UInt8]? {
        return (mode == .hex) ? HexBytes.parseHex(text) : HexBytes.latin1(text)
    }

    func findNext() { find(forward: true) }
    func findPrevious() { find(forward: false) }

    @discardableResult
    private func find(forward: Bool) -> Bool {
        let state = hexEdit
        guard let bytes = pattern(state.findText, mode: state.mode), !bytes.isEmpty else {
            state.message = (state.mode == .hex) ? "Type hex bytes to find (pairs of digits)." : "Type text to find."
            NSSound.beep()
            return false
        }
        let size = hexSpaceSize
        guard bytes.count <= size else {
            state.message = "Not found."
            NSSound.beep()
            return false
        }
        let starts = 0..<(size - bytes.count + 1)
        var hit: Int?
        var wrapped = false
        if (forward) {
            let from = min(selection?.upperBound ?? hexViewStart, starts.upperBound)
            hit = search(bytes, in: from..<starts.upperBound, forward: true)
            if (hit == nil) {
                hit = search(bytes, in: 0..<from, forward: true)
                wrapped = true
            }
        } else {
            let before = min(selection?.lowerBound ?? hexViewStart, starts.upperBound)
            hit = search(bytes, in: 0..<before, forward: false)
            if (hit == nil) {
                hit = search(bytes, in: before..<starts.upperBound, forward: false)
                wrapped = true
            }
        }
        guard let hit else {
            state.message = "Not found."
            NSSound.beep()
            return false
        }
        state.message = wrapped ? FindWrap.message(forward: forward) : ""
        show(hit..<(hit + bytes.count))
        return true
    }

    /// The first (or last, backward) start in `starts` where `bytes` are, read a chunk at a time.
    private func search(_ bytes: [UInt8], in starts: Range<Int>, forward: Bool) -> Int? {
        guard !starts.isEmpty else { return nil }
        let chunk = 0x10000
        var chunks = stride(from: starts.lowerBound, to: starts.upperBound, by: chunk).map {
            $0..<min($0 + chunk, starts.upperBound)
        }
        if (!forward) { chunks.reverse() }
        for range in chunks {
            let data = readBytes(range.lowerBound..<(range.upperBound + bytes.count - 1))
            let offsets = forward ? Array(0..<range.count) : Array((0..<range.count).reversed())
            for i in offsets where data[i] == bytes[0] && data[i..<(i + bytes.count)].elementsEqual(bytes) {
                return range.lowerBound + i
            }
        }
        return nil
    }

    /// The find and replace bytes, when both parse and are the same length.
    var replacement: (find: [UInt8], replace: [UInt8])? {
        let state = hexEdit
        guard let find = pattern(state.findText, mode: state.mode), let replace = pattern(state.replaceText, mode: state.mode),
              !find.isEmpty, find.count == replace.count else { return nil }
        return (find, replace)
    }

    /// Replaces the selection if it's what's being found, then finds the next.
    func replace() {
        guard isPaused, let (find, replace) = replacement else { return NSSound.beep() }
        if let selection, readBytes(selection) == find {
            apply(selection.lowerBound, replace, actionName: "Replace")
        }
        self.find(forward: true)
    }

    func replaceAll() {
        guard isPaused, let (find, replace) = replacement else { return NSSound.beep() }
        hexEdit.expireUndo()
        let starts = 0..<(hexSpaceSize - find.count + 1)
        var from = 0
        var count = 0
        var first: Range<Int>? = nil
        while let hit = search(find, in: from..<max(from, starts.upperBound), forward: true) {
            guard exchange(hit, replace, actionName: "Replace All") else { break }
            first = first ?? hit..<(hit + find.count)
            count += 1
            from = hit + find.count
        }
        hexEdit.message = (count == 1) ? "1 replaced." : "\(count) replaced."
        if let first { show(first) } else { NSSound.beep() }
    }

    // MARK: Copy and paste

    func copy(ascii: Bool) {
        guard let selection else { return NSSound.beep() }
        let bytes = readBytes(selection)
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        if (ascii) {
            pasteboard.setString(HexBytes.latin1String(bytes), forType: .string)
            pasteboard.setData(Data(bytes), forType: .tiBytes)
        } else {
            pasteboard.setString(bytes.map { $0.hex() }.joined(separator: " "), forType: .string)
        }
    }

    /// Overwrites from the start of the selection, up to the end of the space.
    func paste(ascii: Bool) {
        guard isPaused, isHexWritable, let selection else { return NSSound.beep() }
        let pasteboard = NSPasteboard.general
        let bytes: [UInt8]?
        if (ascii) {
            bytes = pasteboard.data(forType: .tiBytes).map { [UInt8]($0) }
                ?? pasteboard.string(forType: .string).flatMap { HexBytes.latin1($0) }
        } else {
            bytes = pasteboard.string(forType: .string).flatMap { HexBytes.parseHex($0) }
        }
        guard let bytes, !bytes.isEmpty else { return NSSound.beep() }
        apply(selection.lowerBound, bytes, actionName: "Paste")
    }
}


enum HexBytes {
    /// Hex bytes typed or pasted: pairs of digits, with any spaces, commas or ">" between.
    /// Only the hex digits of `text`, in capitals.
    static func hexDigits(_ text: String) -> String {
        String(text.uppercased().filter { $0.isASCII && $0.isHexDigit })
    }

    static func parseHex(_ text: String) -> [UInt8]? {
        let digits = Array(text.filter { !($0.isWhitespace || $0 == "," || $0 == ">") })
        guard (digits.count % 2 == 0), digits.allSatisfy({ $0.isHexDigit }) else { return nil }
        return stride(from: 0, to: digits.count, by: 2).map { UInt8(String(digits[$0...($0 + 1)]), radix: 16)! }
    }

    /// Each character as the byte of its code (Latin-1), or nil if one is past U+00FF.
    static func latin1(_ text: String) -> [UInt8]? {
        var bytes: [UInt8] = []
        for scalar in text.unicodeScalars {
            guard scalar.value <= 0xff else { return nil }
            bytes.append(UInt8(scalar.value))
        }
        return bytes
    }

    /// Every byte as the character with its code, so any value survives a copy.
    static func latin1String(_ bytes: [UInt8]) -> String {
        var string = ""
        string.unicodeScalars.append(contentsOf: bytes.map { Unicode.Scalar($0) })
        return string
    }
}
