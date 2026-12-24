//
//  TextPaster.swift
//  TiMac
//
//  Types text into the emulated keyboard, one key at a time, as a person would.
//

import AppKit
import Observation

/// Pastes text by pressing and releasing keys in `KeyboardMatrix`, through the same key mapping as
/// the Mac keyboard (US layout). Each key stays down until the TI's own keyboard scans have seen it,
/// then up until they've seen it released (see KeyboardMatrix's paste pacing), so a line's Enter
/// simply waits for the interpreter to come back for keys. The CPU runs in turbo for the whole paste
/// and drops back as soon as the last key has been seen. Characters the TI keyboard has no key for
/// are skipped.
@MainActor @Observable final class TextPaster {
    static let shared = TextPaster()

    private(set) var isPasting = false {
        didSet { if (isPasting != oldValue) { setTurbo(isPasting) } }
    }

    // Off for software that never scans the keyboard after the last key, which would stay in turbo
    private var usesTurbo = true

    /// Typing has the CPU at maximum speed, whatever Emulator > Speed says.
    nonisolated(unsafe) private(set) static var isTurboNeeded = false

    private func setTurbo(_ isOn: Bool) {
        Self.isTurboNeeded = isOn && usesTurbo
        TMS9900CPU.shared.turboMode = Self.isTurboNeeded || SettingsModel.getCPUSpeed() == .maximum
    }

    // Real-time pacing, in milliseconds: the last key's hold once turbo is off (in case nothing
    // scans the keyboard after it, such as RUN), and the pause after an Alpha Lock change
    static let holdTime = 60
    static let releaseTime = 60

    private var generation = 0
    private let keyboard = KeyboardMatrix.shared
    // The key down now, and its KeyboardMatrix watch id
    private var heldStroke: Stroke?
    private var watchID = 0
    // The key's cell while its modifiers wait for a pass to see them
    private var pendingKeyCell: KeyboardMatrixLocation?
    // Whether heldStroke is a {HOLD}, and the keys {HOLD} left down
    private var isHolding = false
    private var heldKeys: [Stroke] = []

    // typeKeys: each key's hold (and the gap after it) in milliseconds, instead of scan pacing
    private var keyTime: Int?

    // Called once typing finishes or stops (the MCP server's type tool)
    private var finishHandlers: [() -> Void] = []

    private init() {
    }

    /// Calls `handler` once nothing is left to type: at once if idle, else when typing finishes or stops.
    func whenFinished(_ handler: @escaping () -> Void) {
        if (isPasting) {
            finishHandlers.append(handler)
        } else {
            handler()
        }
    }

    private func callFinishHandlers() {
        let handlers = finishHandlers
        finishHandlers.removeAll()
        handlers.forEach { $0() }
    }

    /// Pastes the Mac clipboard's text
    func pasteClipboard() {
        if let text = NSPasteboard.general.string(forType: .string) {
            paste(text)
        }
    }

    /// Types the text, replacing anything still being typed. The text is taken literally.
    func paste(_ text: String) {
        stop()
        usesTurbo = true
        enqueue(Self.steps(for: text, fortyKey: Console.current.hasFortyKeyKeyboard, escapes: false))
    }

    /// Types the text after anything still being typed (the accessibility text input), with the
    /// escape notation:
    /// - `{FCTN+X}`, `{CTRL+M}`, `{SHIFT+E}`, `{CTRL+FCTN+1}`: modifiers pressed first, then one key
    ///   (a letter, digit or unshifted symbol, or ENTER or SPACE). Not FCTN or CTRL on the 99/4.
    /// - `{ENTER}`, `{SPACE}`: those keys.
    /// - `{WAIT 500}`: a pause, in milliseconds (at most 60000).
    /// - `{READY}`: waits (up to 60 s) until the TI is steadily scanning the keyboard, such as at a
    ///   prompt after a program or cartridge has started.
    /// - `{ALPHA ON}`, `{ALPHA OFF}`: Alpha Lock (until the emulator window next becomes key,
    ///   when it follows Caps Lock again).
    /// - `{HOLD X}`, `{HOLD FCTN+S}`: presses that key (and modifiers) until `{RELEASE X}`, or
    ///   `{RELEASE}` for every held key, for games that read a key held down. Typing another key
    ///   hides held ones for one scan pass.
    /// - On the Geneve, FCTN is also `ALT`, and `{F1}` to `{F12}`, `{ESC}`, `{TAB}`, `{BACKSPACE}`, `{UP}`, `{DOWN}`, `{LEFT}`,
    ///   `{RIGHT}`, `{INS}`, `{DEL}`, `{HOME}`, `{END}`, `{PGUP}`, `{PGDN}` and `{PAUSE}` are keys, with or without modifiers.
    ///   Alpha Lock is its Caps Lock, until this typing ends.
    /// - `{{` types `{`. Anything else in braces is typed literally.
    /// Names are case-insensitive. Without `turbo`, the CPU keeps its normal speed while typing.
    func typeText(_ text: String, turbo: Bool = true) {
        usesTurbo = turbo
        keyTime = nil
        enqueue(Self.steps(for: text, fortyKey: Console.current.hasFortyKeyKeyboard, escapes: true))
    }

    /// Types the text (same escapes) by timing alone, as a person's key presses: each key is down
    /// for `milliseconds`, then up as long, whether or not the TI scanned it, and no turbo. For
    /// software that reads the keyboard itself rather than through KSCAN, where `typeText` would
    /// wait forever for a scan that never sees the key.
    func typeKeys(_ text: String, milliseconds: Int) {
        if (isPasting) && (keyTime == nil) {
            stop()
        }
        usesTurbo = false
        keyTime = min(max(milliseconds, 10), 5000)
        enqueue(Self.steps(for: text, fortyKey: Console.current.hasFortyKeyKeyboard, escapes: true))
    }

    func stop() {
        generation += 1
        queue.removeAll()
        keyTime = nil
        if (!heldKeys.isEmpty) {
            heldKeys.removeAll()
            keyboard.releaseAllKeys()
        }
        if (isPasting) {
            heldStroke = nil
            pendingKeyCell = nil
            keyboard.endPasteWatch()
            isPasting = false
            keyboard.releaseAllKeys()
        }
        callFinishHandlers()
    }

    private struct Stroke: Equatable {
        let keyCode: CGKeyCode
        let shift: Bool
        var modifiers: [CGKeyCode] = []     // TI SHIFT, FCTN or CTRL, pressed before the key
    }

    private enum Step {
        case key(Stroke)
        case wait(Int)
        case ready
        case alphaLock(Bool)
        case hold(Stroke)
        case release(Stroke?)   // nil: every held key
    }

    private var queue: [Step] = []

    private func isTypable(_ step: Step) -> Bool {
        let stroke: Stroke
        switch step {
        case .key(let key), .hold(let key):
            stroke = key
        default:
            return true
        }
        if (!stroke.modifiers.isEmpty) {
            return keyboard.hasMapping(stroke.keyCode) && stroke.modifiers.allSatisfy { keyboard.hasMapping($0) }
        }
        return keyboard.hasMapping(stroke.keyCode) || (stroke.shift && keyboard.hasShiftedMapping(stroke.keyCode))
    }

    private func enqueue(_ steps: [Step]) {
        // The TI-99/8's BASIC scans once while it handles a line, and discards the key it finds
        let waitsAfterEnter = Console.current.isTI998
        queue += steps.filter { isTypable($0) }.flatMap { step -> [Step] in
            if waitsAfterEnter, case .key(let stroke) = step, stroke.keyCode == .kVK_Return { return [step, .ready] }
            return [step]
        }
        if (isPasting) && (!queue.isEmpty) {
            setTurbo(true)  // more text after the last key had turned it off
        }
        if (!isPasting) && (!queue.isEmpty) {
            isPasting = true
            keyboard.prepareForPaste()
            runNext(generation: generation)
        }
    }

    private func runNext(generation: Int) {
        guard generation == self.generation else { return }
        guard !queue.isEmpty else {
            finish()
            return
        }
        let step = queue.removeFirst()
        if waitsForPowerUp(before: step, generation: generation) {
            return
        }
        switch step {
        case .wait(let milliseconds):
            after(milliseconds, generation: generation) { [self] in runNext(generation: generation) }
        case .ready:
            waitForReady(lastCount: keyboard.scanPassCount, steadyWindows: 0, waited: 0, generation: generation)
        case .alphaLock(let isLocked):
            keyboard.setPastedAlphaLock(isLocked)
            after(Self.releaseTime, generation: generation) { [self] in runNext(generation: generation) }
        case .key(let stroke):
            if let keyTime {
                pressTimed(stroke, milliseconds: keyTime, generation: generation)
            } else {
                press(stroke, hold: false, generation: generation)
            }
        case .hold(let stroke):
            press(stroke, hold: true, generation: generation)
        case .release(let stroke):
            for key in heldKeys where (stroke == nil) || (key == stroke) {
                releaseKeys(key)
            }
            heldKeys.removeAll { (stroke == nil) || ($0 == stroke) }
            after(Self.releaseTime, generation: generation) { [self] in runNext(generation: generation) }
        }
    }

    // After a reset the 4A's power-up code (GROM >0108) scans keyboard modes 5 to 1 back to back
    // to clear the key buffers, and ignores what it finds: a key pasted then was seen there,
    // released, and lost at the title screen. So the first key after a recent reset waits until
    // the TI scans steadily, as {READY} does (at most 3 s from the reset). Not for typeKeys, whose
    // software may never scan with KSCAN.
    static let powerUpWait = 3000
    // The Geneve's boot ROM takes this long to its prompt with a disk controller fitted, and drops earlier keys.
    // A {HOLD} goes down at once, for the boot ROMs that look for a key being held.
    static let genevePowerUpWait = 20000
    private var handledReset: UInt64 = 0

    private func waitsForPowerUp(before step: Step, generation: Int) -> Bool {
        let isGeneve = Console.current.isGeneve
        switch step {
        case .key: break
        case .hold where !isGeneve: break
        default: return false
        }
        let powerUpWait = isGeneve ? Self.genevePowerUpWait : Self.powerUpWait
        let reset = keyboard.lastSystemReset
        guard (keyTime == nil) && (reset != handledReset) else { return false }
        handledReset = reset
        let elapsed = Int((DispatchTime.now().uptimeNanoseconds &- reset) / 1_000_000)
        guard elapsed < powerUpWait else { return false }
        queue.insert(step, at: 0)
        waitForReady(lastCount: keyboard.scanPassCount, steadyWindows: 0,
                     waited: Self.readyTimeout - (powerUpWait - elapsed), generation: generation)
        return true
    }

    // {READY}: the TI scans the keyboard in every one of this many windows in a row
    static let readyWindow = 50
    static let readyWindows = 6
    static let readyTimeout = 60000

    /// Waits until the TI is steadily scanning the keyboard, as an interpreter at its prompt does.
    /// A lone pass isn't enough: Extended BASIC makes one as it starts, then spends seconds looking
    /// for DSK1.LOAD before it reads keys, and a key typed then is lost.
    private func waitForReady(lastCount: Int, steadyWindows: Int, waited: Int, generation: Int) {
        guard (steadyWindows < Self.readyWindows) && (waited < Self.readyTimeout) else {
            runNext(generation: generation)
            return
        }
        after(Self.readyWindow, generation: generation) { [self] in
            let count = keyboard.scanPassCount
            waitForReady(lastCount: count, steadyWindows: (count != lastCount) ? steadyWindows + 1 : 0,
                         waited: waited + Self.readyWindow, generation: generation)
        }
    }

    private func after(_ milliseconds: Int, generation: Int, _ action: @escaping () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(milliseconds)) { [self] in
            guard generation == self.generation else { return }
            action()
        }
    }

    /// A Mac-shifted key with its own 4A combo (FCTN) presses it alone; otherwise Mac Shift means
    /// TI SHIFT. The 99/4's shifted combos rely on Mac Shift holding TI SHIFT, so they always press it.
    private func usesTIShift(_ stroke: Stroke) -> Bool {
        stroke.shift && (Console.current.hasFortyKeyKeyboard || !keyboard.hasShiftedMapping(stroke.keyCode))
    }

    private func flags(_ stroke: Stroke) -> NSEvent.ModifierFlags {
        stroke.modifiers.isEmpty && stroke.shift ? [.shift] : []
    }

    /// The modifiers this stroke presses before its key
    private func modifierKeys(_ stroke: Stroke) -> [CGKeyCode] {
        stroke.modifiers.isEmpty ? (usesTIShift(stroke) ? [.kVK_Shift] : []) : stroke.modifiers
    }

    /// Modifiers go down first, and the key only once a pass has seen them: the 99/4's KSCAN reads
    /// column 0 (SHIFT) before the key's column, so pressing both at once could give the plain key.
    private func press(_ stroke: Stroke, hold: Bool, generation: Int) {
        let isMacShifted = stroke.modifiers.isEmpty && stroke.shift
        guard let cell = keyboard.pasteCell(for: stroke.keyCode, shift: isMacShifted) else {
            runNext(generation: generation)
            return
        }
        heldStroke = stroke
        isHolding = hold
        keyboard.onPasteScan = { [weak self] event, id in
            self?.scanned(event, id: id, generation: generation)
        }
        let modifiers = modifierKeys(stroke)
        for modifier in modifiers {
            _ = keyboard.setKeyPressed(keyCode: modifier, isPressed: true, modifierFlags: modifier == .kVK_Shift ? [.shift] : [])
        }
        if let modifierCell = modifiers.last.flatMap({ keyboard.pasteCell(for: $0, shift: false) }) {
            pendingKeyCell = cell
            watchID = keyboard.watchPastedKey(modifierCell, isModifier: true)
        } else {
            pressKey(stroke, cell: cell)
        }
    }

    /// typeKeys: modifiers, then the key a fifth of the hold later (the 99/4 reads SHIFT first),
    /// released after the hold, then a gap as long before the next step
    private func pressTimed(_ stroke: Stroke, milliseconds: Int, generation: Int) {
        guard keyboard.pasteCell(for: stroke.keyCode, shift: stroke.modifiers.isEmpty && stroke.shift) != nil else {
            runNext(generation: generation)
            return
        }
        let modifiers = modifierKeys(stroke)
        for modifier in modifiers {
            _ = keyboard.setKeyPressed(keyCode: modifier, isPressed: true, modifierFlags: modifier == .kVK_Shift ? [.shift] : [])
        }
        after(modifiers.isEmpty ? 0 : milliseconds / 5, generation: generation) { [self] in
            _ = keyboard.setKeyPressed(keyCode: stroke.keyCode, isPressed: true, modifierFlags: flags(stroke))
            after(milliseconds, generation: generation) { [self] in
                releaseKeys(stroke)
                after(milliseconds, generation: generation) { [self] in runNext(generation: generation) }
            }
        }
    }

    private func pressKey(_ stroke: Stroke, cell: KeyboardMatrixLocation) {
        pendingKeyCell = nil
        _ = keyboard.setKeyPressed(keyCode: stroke.keyCode, isPressed: true, modifierFlags: flags(stroke))
        watchID = keyboard.watchPastedKey(cell, hold: isHolding)
    }

    private func scanned(_ event: KeyboardMatrix.PasteScanEvent, id: Int, generation: Int) {
        guard (generation == self.generation) && (id == watchID), let stroke = heldStroke else { return }
        if let cell = pendingKeyCell {
            // Modifiers seen (a later pass may already hide them; the key's watch shows them again)
            pressKey(stroke, cell: cell)
            return
        }
        switch event {
        case .seen where isHolding:
            // {HOLD}: it stays down, unwatched, until {RELEASE}
            heldKeys.append(stroke)
            heldStroke = nil
            watchID += 1
            runNext(generation: generation)
        case .seen:
            // The last key: back to normal speed now, so what it starts (RUN, LIST) isn't in turbo
            if (queue.isEmpty) {
                setTurbo(false)
                after(Self.holdTime, generation: generation) { [self] in
                    guard id == watchID else { return }
                    releaseHeld()
                    finish()
                }
            }
        case .released:
            releaseHeld()
            runNext(generation: generation)
        }
    }

    private func releaseHeld() {
        guard let stroke = heldStroke else { return }
        heldStroke = nil
        watchID += 1
        releaseKeys(stroke)
    }

    private func releaseKeys(_ stroke: Stroke) {
        _ = keyboard.setKeyPressed(keyCode: stroke.keyCode, isPressed: false, modifierFlags: flags(stroke))
        for modifier in modifierKeys(stroke).reversed() {
            _ = keyboard.setKeyPressed(keyCode: modifier, isPressed: false, modifierFlags: [])
        }
    }

    private func finish() {
        keyboard.endPasteWatch()
        keyTime = nil
        isPasting = false
        callFinishHandlers()
    }

    /// The keys (Mac keys, US layout) that type the text. The 99/4 has upper-case letters only,
    /// and its SHIFT makes letters into symbols, so letters are typed unshifted there.
    private static func steps(for text: String, fortyKey: Bool, escapes: Bool) -> [Step] {
        var steps: [Step] = []
        var lastWasCR = false
        var index = text.startIndex
        while index < text.endIndex {
            let character = text[index]
            index = text.index(after: index)
            if (escapes) && (character == "{") {
                if (index < text.endIndex) && (text[index] == "{") {
                    index = text.index(after: index)
                    steps += literalSteps(for: "{", fortyKey: fortyKey)
                    continue
                }
                if let close = text[index...].firstIndex(of: "}"),
                   let step = escapeStep(String(text[index..<close])) {
                    steps.append(step)
                    index = text.index(after: close)
                    lastWasCR = false
                    continue
                }
            }
            if (character == "\r\n") || (character == "\r") || (character == "\n") {
                // CR LF is one character in Swift; a lone LF after a CR is skipped too
                if !(character == "\n" && lastWasCR) {
                    steps.append(.key(Stroke(keyCode: .kVK_Return, shift: false)))
                }
                lastWasCR = (character == "\r")
                continue
            }
            lastWasCR = false
            steps += literalSteps(for: character, fortyKey: fortyKey)
        }
        return steps
    }

    private static func literalSteps(for character: Character, fortyKey: Bool) -> [Step] {
        if character.isLetter, character.isASCII, let lower = character.lowercased().first,
           let keyCode = letterKeys[lower] {
            return [.key(Stroke(keyCode: keyCode, shift: !fortyKey && character.isUppercase))]
        } else if character == "\t" && Console.current.isGeneve {
            return [.key(Stroke(keyCode: .kVK_Tab, shift: false))]
        } else if let keyCode = plainKeys[character] {
            return [.key(Stroke(keyCode: keyCode, shift: false))]
        } else if let keyCode = shiftedKeys[character] {
            return [.key(Stroke(keyCode: keyCode, shift: true))]
        }
        return []
    }

    private static let modifierKeys: [String: CGKeyCode] = [
        "FCTN": .kVK_Option, "CTRL": .kVK_Control, "SHIFT": .kVK_Shift,
    ]

    /// The Geneve's keys that type no character
    private static let geneveKeys: [String: CGKeyCode] = [
        "ESC": .kVK_Escape, "TAB": .kVK_Tab, "BACKSPACE": .kVK_Delete, "UP": .kVK_UpArrow, "DOWN": .kVK_DownArrow,
        "LEFT": .kVK_LeftArrow, "RIGHT": .kVK_RightArrow, "INS": .kVK_Help, "DEL": .kVK_ForwardDelete, "HOME": .kVK_Home,
        "END": .kVK_End, "PGUP": .kVK_PageUp, "PGDN": .kVK_PageDown, "PAUSE": .kVK_F15,
        "F1": .kVK_F1, "F2": .kVK_F2, "F3": .kVK_F3, "F4": .kVK_F4, "F5": .kVK_F5, "F6": .kVK_F6, "F7": .kVK_F7, "F8": .kVK_F8,
        "F9": .kVK_F9, "F10": .kVK_F10, "F11": .kVK_F11, "F12": .kVK_F12,
    ]

    /// The step for the text between braces, or nil to type it literally
    private static func escapeStep(_ body: String) -> Step? {
        let name = body.trimmingCharacters(in: .whitespaces).uppercased()
        let words = name.split(separator: " ", omittingEmptySubsequences: true)
        if (words.count == 2) && (words[0] == "WAIT"), let milliseconds = Int(words[1]),
           (0...60000).contains(milliseconds) {
            return .wait(milliseconds)
        }
        if (name == "READY") {
            return .ready
        }
        if (name == "RELEASE") {
            return .release(nil)
        }
        if (words.count == 2) && ((words[0] == "HOLD") || (words[0] == "RELEASE")), let stroke = stroke(String(words[1])) {
            return (words[0] == "HOLD") ? .hold(stroke) : .release(stroke)
        }
        if (words.count == 2) && (words[0] == "ALPHA") && ((words[1] == "ON") || (words[1] == "OFF")) {
            return .alphaLock(words[1] == "ON")
        }
        if (name.count == 1) {
            return nil    // "{A}" is just text
        }
        return stroke(name).map { .key($0) }
    }

    /// MOD+MOD+KEY (upper case), or a lone key such as "S" or "ENTER"
    private static func stroke(_ name: String) -> Stroke? {        // MOD+MOD+KEY; the key may itself be "+"
        var parts = name.split(separator: "+", omittingEmptySubsequences: false).map(String.init)
        if (name.hasSuffix("++")) {
            parts.removeLast(2)
            parts.append("+")
        }
        guard let keyName = parts.last else { return nil }
        var modifiers: [CGKeyCode] = []
        for part in parts.dropLast() {
            guard let modifier = modifierKeys[(part == "ALT") && Console.current.isGeneve ? "FCTN" : part], !modifiers.contains(modifier) else { return nil }
            modifiers.append(modifier)
        }
        let keyCode: CGKeyCode
        switch keyName {
        case "ENTER", "RETURN":
            keyCode = .kVK_Return
        case "SPACE":
            keyCode = .kVK_Space
        case _ where Console.current.isGeneve && geneveKeys[keyName] != nil:
            keyCode = geneveKeys[keyName]!
        default:
            guard keyName.count == 1, let character = keyName.first else { return nil }
            if let letter = letterKeys[Character(character.lowercased())] {
                keyCode = letter
            } else if let plain = plainKeys[character], character != "\t" {
                keyCode = plain
            } else {
                return nil
            }
        }
        return Stroke(keyCode: keyCode, shift: false, modifiers: modifiers)
    }

    private static let letterKeys: [Character: CGKeyCode] = [
        "a": .kVK_ANSI_A, "b": .kVK_ANSI_B, "c": .kVK_ANSI_C, "d": .kVK_ANSI_D, "e": .kVK_ANSI_E,
        "f": .kVK_ANSI_F, "g": .kVK_ANSI_G, "h": .kVK_ANSI_H, "i": .kVK_ANSI_I, "j": .kVK_ANSI_J,
        "k": .kVK_ANSI_K, "l": .kVK_ANSI_L, "m": .kVK_ANSI_M, "n": .kVK_ANSI_N, "o": .kVK_ANSI_O,
        "p": .kVK_ANSI_P, "q": .kVK_ANSI_Q, "r": .kVK_ANSI_R, "s": .kVK_ANSI_S, "t": .kVK_ANSI_T,
        "u": .kVK_ANSI_U, "v": .kVK_ANSI_V, "w": .kVK_ANSI_W, "x": .kVK_ANSI_X, "y": .kVK_ANSI_Y,
        "z": .kVK_ANSI_Z,
    ]

    private static let plainKeys: [Character: CGKeyCode] = [
        "1": .kVK_ANSI_1, "2": .kVK_ANSI_2, "3": .kVK_ANSI_3, "4": .kVK_ANSI_4, "5": .kVK_ANSI_5,
        "6": .kVK_ANSI_6, "7": .kVK_ANSI_7, "8": .kVK_ANSI_8, "9": .kVK_ANSI_9, "0": .kVK_ANSI_0,
        " ": .kVK_Space, "-": .kVK_ANSI_Minus, "=": .kVK_ANSI_Equal, "[": .kVK_ANSI_LeftBracket,
        "]": .kVK_ANSI_RightBracket, "\\": .kVK_ANSI_Backslash, ";": .kVK_ANSI_Semicolon,
        "'": .kVK_ANSI_Quote, ",": .kVK_ANSI_Comma, ".": .kVK_ANSI_Period, "/": .kVK_ANSI_Slash,
        "`": .kVK_ANSI_Grave, "\t": .kVK_Space,
    ]

    private static let shiftedKeys: [Character: CGKeyCode] = [
        "!": .kVK_ANSI_1, "@": .kVK_ANSI_2, "#": .kVK_ANSI_3, "$": .kVK_ANSI_4, "%": .kVK_ANSI_5,
        "^": .kVK_ANSI_6, "&": .kVK_ANSI_7, "*": .kVK_ANSI_8, "(": .kVK_ANSI_9, ")": .kVK_ANSI_0,
        "_": .kVK_ANSI_Minus, "+": .kVK_ANSI_Equal, "{": .kVK_ANSI_LeftBracket,
        "}": .kVK_ANSI_RightBracket, "|": .kVK_ANSI_Backslash, ":": .kVK_ANSI_Semicolon,
        "\"": .kVK_ANSI_Quote, "<": .kVK_ANSI_Comma, ">": .kVK_ANSI_Period, "?": .kVK_ANSI_Slash,
        "~": .kVK_ANSI_Grave,
    ]
}
