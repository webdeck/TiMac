//
//  KeyboardTextInputView.swift
//  TI994A
//
//  An accessibility text area over the emulator screen. Text that assistive technology (or an
//  automation tool) writes into it is typed on the TI keyboard by TextPaster.
//

import AppKit
import SwiftUI

/// Covers the emulator screen as an accessibility text area. Text written to it is handed to
/// `TextPaster.typeText`. Its value is a transcript of what it has typed (the last
/// `transcriptLimit` characters), so a writer can read its text back; a value written that starts
/// with the transcript types only what follows it. It takes no mouse or keyboard events.
struct KeyboardTextInputView: NSViewRepresentable {
    func makeNSView(context: Context) -> KeyboardTextInputNSView {
        KeyboardTextInputNSView()
    }

    func updateNSView(_ nsView: KeyboardTextInputNSView, context: Context) {
    }
}

final class KeyboardTextInputNSView: NSView {
    static let transcriptLimit = 4096
    private var transcript = ""

    // Mouse events go through to the views below
    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override var acceptsFirstResponder: Bool {
        false
    }

    override func isAccessibilityElement() -> Bool {
        true
    }

    override func accessibilityRole() -> NSAccessibility.Role? {
        .textArea
    }

    override func accessibilityRoleDescription() -> String? {
        "TI keyboard"
    }

    override func accessibilityLabel() -> String? {
        "TI-99/4A keyboard"
    }

    override func accessibilityHelp() -> String? {
        "Text entered here is typed on the TI keyboard"
    }

    override func isAccessibilityEnabled() -> Bool {
        true
    }

    override func accessibilityHitTest(_ point: NSPoint) -> Any? {
        self
    }

    override func accessibilityValue() -> Any? {
        transcript
    }

    override func setAccessibilityValue(_ accessibilityValue: Any?) {
        var text = (accessibilityValue as? String) ?? (accessibilityValue as? NSAttributedString)?.string ?? ""
        if (!transcript.isEmpty) && text.hasPrefix(transcript) {
            text.removeFirst(transcript.count)
        }
        type(text)
    }

    override func accessibilitySelectedText() -> String? {
        ""
    }

    override func setAccessibilitySelectedText(_ accessibilitySelectedText: String?) {
        type(accessibilitySelectedText ?? "")
    }

    // The insertion point is always at the end
    override func accessibilitySelectedTextRange() -> NSRange {
        NSRange(location: (transcript as NSString).length, length: 0)
    }

    override func setAccessibilitySelectedTextRange(_ accessibilitySelectedTextRange: NSRange) {
    }

    override func accessibilityNumberOfCharacters() -> Int {
        (transcript as NSString).length
    }

    override func accessibilityVisibleCharacterRange() -> NSRange {
        NSRange(location: 0, length: (transcript as NSString).length)
    }

    override func accessibilityInsertionPointLineNumber() -> Int {
        0
    }

    override func isAccessibilitySelectorAllowed(_ selector: Selector) -> Bool {
        true
    }

    private func type(_ text: String) {
        guard !text.isEmpty else { return }
        transcript += text
        if (transcript.count > Self.transcriptLimit) {
            transcript.removeFirst(transcript.count - Self.transcriptLimit)
        }
        NSAccessibility.post(element: self, notification: .valueChanged)
        DispatchQueue.main.async {
            TextPaster.shared.typeText(text)
        }
    }
}
