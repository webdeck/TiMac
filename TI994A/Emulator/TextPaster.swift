//
//  TextPaster.swift
//  TI994A
//
//  Types text into the emulated keyboard, one key at a time, as a person would.
//

import AppKit
import Observation

/// Pastes text by pressing and releasing keys in `KeyboardMatrix`, through the same key mapping as
/// the Mac keyboard (US layout). Each key is held long enough for the console's KSCAN to see it
/// and released long enough for a repeated key to count twice. Return gets a longer pause, so a
/// program line is entered before the next one starts. Characters the TI keyboard has no key for
/// are skipped.
@MainActor @Observable final class TextPaster {
    static let shared = TextPaster()

    private(set) var isPasting = false

    // Real-time pacing, in milliseconds
    static let holdTime = 60
    static let shiftLeadTime = 30       // TI SHIFT goes down this long before its key
    static let fortyKeyComboHoldTime = 100  // the 99/4's combos press their key 40 ms after SHIFT
    static let releaseTime = 60
    static let returnReleaseTime = 400

    private var generation = 0
    private let keyboard = KeyboardMatrix.shared

    private init() {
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
        enqueue(Self.steps(for: text, fortyKey: Console.current.hasFortyKeyKeyboard, escapes: false))
    }

    /// Types the text after anything still being typed (the accessibility text input), with the
    /// escape notation:
    /// - `{FCTN+X}`, `{CTRL+M}`, `{SHIFT+E}`, `{CTRL+FCTN+1}`: modifiers pressed first, then one key
    ///   (a letter, digit or unshifted symbol, or ENTER or SPACE). Not FCTN or CTRL on the 99/4.
    /// - `{ENTER}`, `{SPACE}`: those keys.
    /// - `{WAIT 500}`: a pause, in milliseconds (at most 60000).
    /// - `{ALPHA ON}`, `{ALPHA OFF}`: Alpha Lock (until the emulator window next becomes key,
    ///   when it follows Caps Lock again).
    /// - `{{` types `{`. Anything else in braces is typed literally.
    /// Names are case-insensitive.
    func typeText(_ text: String) {
        enqueue(Self.steps(for: text, fortyKey: Console.current.hasFortyKeyKeyboard, escapes: true))
    }

    func stop() {
        generation += 1
        queue.removeAll()
        if (isPasting) {
            isPasting = false
            keyboard.releaseAllKeys()
        }
    }

    private struct Stroke {
        let keyCode: CGKeyCode
        let shift: Bool
        var modifiers: [CGKeyCode] = []     // TI SHIFT, FCTN or CTRL, pressed before the key
    }

    private enum Step {
        case key(Stroke)
        case wait(Int)
        case alphaLock(Bool)
    }

    private var queue: [Step] = []

    private func isTypable(_ step: Step) -> Bool {
        guard case .key(let stroke) = step else { return true }
        if (!stroke.modifiers.isEmpty) {
            return keyboard.hasMapping(stroke.keyCode) && stroke.modifiers.allSatisfy { keyboard.hasMapping($0) }
        }
        return keyboard.hasMapping(stroke.keyCode) || (stroke.shift && keyboard.hasShiftedMapping(stroke.keyCode))
    }

    private func enqueue(_ steps: [Step]) {
        queue += steps.filter { isTypable($0) }
        if (!isPasting) && (!queue.isEmpty) {
            isPasting = true
            runNext(generation: generation)
        }
    }

    private func runNext(generation: Int) {
        guard generation == self.generation else { return }
        guard !queue.isEmpty else {
            isPasting = false
            return
        }
        let after = { (milliseconds: Int, action: @escaping () -> Void) in
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(milliseconds)) { [self] in
                guard generation == self.generation else { return }
                action()
            }
        }
        let stroke: Stroke
        switch queue.removeFirst() {
        case .wait(let milliseconds):
            after(milliseconds) { [self] in runNext(generation: generation) }
            return
        case .alphaLock(let isLocked):
            keyboard.setAlphaLock(isLocked)
            after(Self.releaseTime) { [self] in runNext(generation: generation) }
            return
        case .key(let key):
            stroke = key
        }
        if (!stroke.modifiers.isEmpty) {
            // Explicit TI modifiers: each goes down in turn, then the key; released in reverse
            for modifier in stroke.modifiers {
                _ = keyboard.setKeyPressed(keyCode: modifier, isPressed: true, modifierFlags: [])
            }
            after(Self.shiftLeadTime) { [self] in
                _ = keyboard.setKeyPressed(keyCode: stroke.keyCode, isPressed: true, modifierFlags: [])
                after(Self.fortyKeyComboHoldTime) { [self] in
                    _ = keyboard.setKeyPressed(keyCode: stroke.keyCode, isPressed: false, modifierFlags: [])
                    for modifier in stroke.modifiers.reversed() {
                        _ = keyboard.setKeyPressed(keyCode: modifier, isPressed: false, modifierFlags: [])
                    }
                    after((stroke.keyCode == .kVK_Return) ? Self.returnReleaseTime : Self.releaseTime) { [self] in
                        runNext(generation: generation)
                    }
                }
            }
            return
        }
        let flags: NSEvent.ModifierFlags = stroke.shift ? [.shift] : []
        // A Mac-shifted key with its own 4A combo (FCTN) presses it alone; otherwise Mac Shift
        // means TI SHIFT, pressed a little before the key. The 99/4's shifted combos rely on Mac
        // Shift holding TI SHIFT, so they always press it.
        let usesTIShift = stroke.shift && (Console.current.hasFortyKeyKeyboard || !keyboard.hasShiftedMapping(stroke.keyCode))
        let holdTime = keyboard.isDelayedCombo(stroke.keyCode) && !stroke.shift ? Self.fortyKeyComboHoldTime : Self.holdTime
        let releaseTime = (stroke.keyCode == .kVK_Return) ? Self.returnReleaseTime : Self.releaseTime

        let pressKey = { [self] in
            _ = keyboard.setKeyPressed(keyCode: stroke.keyCode, isPressed: true, modifierFlags: flags)
            after(holdTime) { [self] in
                _ = keyboard.setKeyPressed(keyCode: stroke.keyCode, isPressed: false, modifierFlags: flags)
                if (usesTIShift) {
                    _ = keyboard.setKeyPressed(keyCode: .kVK_Shift, isPressed: false, modifierFlags: [])
                }
                after(releaseTime) { [self] in
                    runNext(generation: generation)
                }
            }
        }
        if (usesTIShift) {
            _ = keyboard.setKeyPressed(keyCode: .kVK_Shift, isPressed: true, modifierFlags: [.shift])
            after(Self.shiftLeadTime, pressKey)
        } else {
            pressKey()
        }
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

    /// The step for the text between braces, or nil to type it literally
    private static func escapeStep(_ body: String) -> Step? {
        let name = body.trimmingCharacters(in: .whitespaces).uppercased()
        let words = name.split(separator: " ", omittingEmptySubsequences: true)
        if (words.count == 2) && (words[0] == "WAIT"), let milliseconds = Int(words[1]),
           (0...60000).contains(milliseconds) {
            return .wait(milliseconds)
        }
        if (words.count == 2) && (words[0] == "ALPHA") && ((words[1] == "ON") || (words[1] == "OFF")) {
            return .alphaLock(words[1] == "ON")
        }
        // MOD+MOD+KEY; the key may itself be "+"
        var parts = name.split(separator: "+", omittingEmptySubsequences: false).map(String.init)
        if (name.hasSuffix("++")) {
            parts.removeLast(2)
            parts.append("+")
        }
        guard let keyName = parts.last else { return nil }
        var modifiers: [CGKeyCode] = []
        for part in parts.dropLast() {
            guard let modifier = modifierKeys[part], !modifiers.contains(modifier) else { return nil }
            modifiers.append(modifier)
        }
        let keyCode: CGKeyCode
        switch keyName {
        case "ENTER", "RETURN":
            keyCode = .kVK_Return
        case "SPACE":
            keyCode = .kVK_Space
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
        if (modifiers.isEmpty) && (keyName.count == 1) {
            return nil    // "{A}" is just text
        }
        return .key(Stroke(keyCode: keyCode, shift: false, modifiers: modifiers))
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
