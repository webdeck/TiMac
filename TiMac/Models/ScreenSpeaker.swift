//
//  ScreenSpeaker.swift
//  TiMac
//

import AVFoundation

/// Edit > Speak Screen and Speak Screen Changes: the TI screen's text in the Mac's voice.
@MainActor
final class ScreenSpeaker {
    static let shared = ScreenSpeaker()
    static let speaksChangesKey = "SpeakScreenChanges"

    private let synthesizer = AVSpeechSynthesizer()
    private var timer: Timer?
    /// The rows as last spoken, and as last seen. A change is spoken once two looks agree.
    private var spoken: [String] = []
    private var seen: [String] = []
    /// What was spoken, for the MCP server
    private(set) var log: [String] = []
    var isSpeaking: Bool { synthesizer.isSpeaking }

    private var rows: [String] { VDP.current.screenText().components(separatedBy: "\n") }

    func speakScreen() {
        guard VDP.current.showsText else {
            speak("The screen is showing graphics.", interrupting: true)
            return
        }
        let text = Self.readable(rows)
        speak(text.isEmpty ? "The screen is blank." : text, interrupting: true)
    }

    func clearLog() { log = [] }

    func stop() { synthesizer.stopSpeaking(at: .immediate) }

    /// Starts or stops speaking changes, as the setting says. What's on the screen now isn't spoken.
    func update() {
        timer?.invalidate()
        timer = nil
        guard UserDefaults.standard.bool(forKey: Self.speaksChangesKey) else {
            stop()
            return
        }
        spoken = rows
        seen = spoken
        let timer = Timer(timeInterval: 0.25, repeats: true) { _ in
            MainActor.assumeIsolated { ScreenSpeaker.shared.look() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func look() {
        guard VDP.current.showsText else { return }
        let new = rows
        defer { seen = new }
        guard let step = Self.step(spoken: spoken, seen: seen, new: new) else { return }
        spoken = step.spoken
        let text = Self.readable(step.rows)
        if (!text.isEmpty) { speak(text, interrupting: step.isNewScreen) }
    }

    private func speak(_ text: String, interrupting: Bool) {
        if (interrupting) { stop() }
        log.append(text)
        if (log.count > 100) { log.removeFirst() }
        synthesizer.speak(AVSpeechUtterance(string: text))
    }

    // MARK: Text

    /// The rows to say: graphics characters, the cursor and rows of punctuation left out, and in lower case, as the voice
    /// spells some words in capitals.
    nonisolated static func readable(_ rows: [String]) -> String {
        rows.map { row in
            row.map { $0 == "·" || $0 == "_" ? " " : String($0) }.joined()
                .split(separator: " ").joined(separator: " ").lowercased()
        }.filter { $0.contains { $0.isLetter || $0.isNumber } }.joined(separator: "\n")
    }

    /// Whether two rows differ only by the blinking cursor, `_` in one of them.
    nonisolated static func isSame(_ a: String, _ b: String) -> Bool {
        if (a == b) { return true }
        let a = Array(a), b = Array(b)
        return (0..<max(a.count, b.count)).allSatisfy { i in
            let x = i < a.count ? a[i] : " ", y = i < b.count ? b[i] : " "
            return x == y || x == "_" || y == "_"
        }
    }

    /// What to say now that the screen shows `new`, and the rows then spoken; nil to look again first.
    nonisolated static func step(spoken: [String], seen: [String], new: [String]) -> (rows: [String], isNewScreen: Bool, spoken: [String])? {
        let change = changes(from: spoken, to: new)
        if (new.count == seen.count && zip(new, seen).allSatisfy(isSame)) {
            return (change.rows, change.isNewScreen, new)
        }
        // Still scrolling: what scrolled in is finished, except the last row. Other edited rows mean
        // BASIC is halfway through moving the screen up.
        guard change.scroll > 0, change.edited == 0, let last = new.lastIndex(where: { !$0.isEmpty }) else { return nil }
        var finished = new
        finished[last] = last + change.scroll < spoken.count ? spoken[last + change.scroll] : ""
        return (changes(from: spoken, to: finished).rows, false, finished)
    }

    /// What's new since `old`: rows that scrolled up aren't, and of a row that was typed on, only the
    /// new part. `isNewScreen` when nothing stayed.
    nonisolated static func changes(from old: [String], to new: [String]) -> (rows: [String], isNewScreen: Bool, scroll: Int, edited: Int) {
        let isBlank = { (row: String) in readable([row]).isEmpty }
        func kept(_ scroll: Int) -> Int {
            zip(new, old.dropFirst(scroll)).filter { !isBlank($0) && isSame($0, $1) }.count
        }
        var scroll = 0, most = kept(0)
        for k in 1..<max(old.count, 2) where kept(k) > most { (scroll, most) = (k, kept(k)) }

        var changed: [String] = []
        var edited = 0
        for (i, row) in new.enumerated() where !row.isEmpty {
            guard i + scroll < old.count else {
                changed.append(row)
                continue
            }
            let before = old[i + scroll]
            if (isSame(row, before)) { continue }
            var prefix = before.replacingOccurrences(of: "_", with: " ")
            while prefix.last == " " { prefix.removeLast() }
            let isTypedOn = most > 0 && row.hasPrefix(prefix)
            if (!isTypedOn) { edited += 1 }
            changed.append(isTypedOn ? String(row.dropFirst(prefix.count)) : row)
        }
        return (changed, most == 0 && changed.contains { !isBlank($0) }, scroll, edited)
    }
}
