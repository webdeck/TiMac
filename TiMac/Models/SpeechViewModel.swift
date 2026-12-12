//
//  SpeechViewModel.swift
//  TiMac
//
//  The Speech Explorer: the TMS5200's status, FIFO and current frame, the phrase being
//  spoken, a scope with energy and pitch history, the log (SpeechLog), and the speech
//  ROM's vocabulary with Speak.
//

import Foundation

enum SpeechTab: String, CaseIterable, Identifiable {
    case scope = "Scope"
    case log = "Log"
    case vocabulary = "Vocabulary"

    var id: String { rawValue }
}

enum SpeechLogFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case commands = "Commands"
    case frames = "Frames"

    var id: String { rawValue }
}


@MainActor
@Observable
final class SpeechViewModel: RefreshableViewModel {
    private(set) var snapshot = SpeechSnapshot()
    private(set) var isRunning = false
    private(set) var phrase: String? = nil
    var selectedTab: SpeechTab = .scope {
        didSet { refresh() }
    }

    var isMuted = false {
        didSet { TMS5220Speech.shared.isOutputMuted = isMuted }
    }

    // Scope
    private(set) var scope: [Int16] = []
    private(set) var energyHistory: [Int] = []
    private(set) var pitchHistory: [Int] = []

    // Log
    private(set) var isRecording = false
    private(set) var logEntries: [SpeechLog.Entry] = []
    private(set) var logTotal = 0
    private var logChanges = -1
    var logFilter: SpeechLogFilter = .all
    /// Find in the log (the vocabulary has its own Search field)
    @ObservationIgnored let logFinder = TextFinder()

    // Vocabulary
    var vocabularyFilter = ""
    /// The last Speak refusal or result, shown under the table
    private(set) var speakMessage: String? = nil

    init() {
        refresh()
    }

    var isPresent: Bool { snapshot.isROMLoaded && snapshot.isEnabled }

    /// Speak is offered only while running with the chip idle: it sends what a program would.
    var canSpeak: Bool { isPresent && isRunning && !snapshot.talkStatus && !snapshot.speakExternal }

    var mode: String {
        snapshot.speakExternal ? "Speak External" : snapshot.talkStatus ? "Speak" : "Idle"
    }

    var vocabulary: [SpeechWord] {
        let words = TMS5220Speech.shared.vocabulary
        let filter = vocabularyFilter.trimmingCharacters(in: .whitespaces)
        return filter.isEmpty ? words : words.filter { $0.word.localizedCaseInsensitiveContains(filter) }
    }

    var filteredLogEntries: [SpeechLog.Entry] {
        switch logFilter {
        case .all: return logEntries
        case .commands: return logEntries.filter { $0.kind != .frame }
        case .frames: return logEntries.filter { $0.kind == .frame }
        }
    }

    func speak(_ word: SpeechWord) {
        speakMessage = Self.speak(address: word.address, name: word.word)
        refresh()
    }

    /// Speaks the ROM phrase at `address`, logging the writes; returns what happened. Shared with MCP.
    static func speak(address: Int, name: String) -> String {
        let speech = TMS5220Speech.shared
        guard speech.isPresent else { return "No speech synthesizer" }
        guard TMS9900CPU.shared.isRunning else { return "Resume first: speech only plays while running" }
        guard let writes = speech.speak(address: address) else { return "The synthesizer is busy speaking" }
        for write in writes {
            SpeechLog.shared.recordWrite(pc: nil, isExplorer: true, byte: write.byte, result: write.result)
        }
        return String(format: "Speaking %@ (VSM >%04X)", name, address)
    }

    func startRecording() {
        SpeechLog.shared.start()
        refresh()
    }

    func stopRecording() {
        SpeechLog.shared.stop()
        refresh()
    }

    func clearLog() {
        SpeechLog.shared.clear()
        refresh()
    }

    func refresh() {
        let speech = TMS5220Speech.shared
        let snapshot = speech.snapshot()
        update(\.snapshot, to: snapshot)
        update(\.isRunning, to: TMS9900CPU.shared.isRunning)
        update(\.phrase, to: snapshot.speakExternal ? nil : snapshot.speakStartAddress.flatMap { speech.words(at: $0) })

        let log = SpeechLog.shared
        update(\.isRecording, to: log.isRecording)
        switch selectedTab {
        case .scope:
            update(\.scope, to: speech.scopeSnapshot())
            let history = speech.historySnapshot()
            update(\.energyHistory, to: history.map(\.energy))
            update(\.pitchHistory, to: history.map(\.pitch))
        case .log:
            // Copy the entries only when they changed (grouped bytes change the last entry)
            let changes = log.changeCount
            if changes != logChanges {
                logChanges = changes
                let (entries, total) = log.snapshot()
                update(\.logEntries, to: entries)
                update(\.logTotal, to: total)
            }
        case .vocabulary:
            break
        }
    }
}
