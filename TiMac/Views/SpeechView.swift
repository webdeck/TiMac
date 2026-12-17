//
//  SpeechView.swift
//  TiMac
//
//  The Speech Explorer window: a status strip (status, FIFO, current frame, phrase, Mute)
//  above Scope, Log and Vocabulary tabs.
//

import SwiftUI

struct SpeechView: View {
    @Bindable private var model = AppModel.shared.speechViewModel

    var body: some View {
        ZStack {
            HostingWindowFinder { window in
                if let window = window {
                    AppModel.shared.registerWindow(.speechExplorer, window.windowNumber)
                }
            }

            Group {
                if model.isPresent {
                    VStack(alignment: .leading, spacing: 12) {
                        SpeechStatusStrip(model: model)
                        TabView(selection: $model.selectedTab) {
                            ForEach(SpeechTab.allCases) { tab in
                                Group {
                                    // Only the tab on screen renders
                                    if (model.selectedTab == tab) {
                                        switch tab {
                                        case .scope: SpeechScopeTab(model: model)
                                        case .log: SpeechLogTab(model: model)
                                        case .vocabulary: SpeechVocabularyTab(model: model)
                                        }
                                    } else {
                                        Color.clear
                                    }
                                }
                                .padding(12)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                                .tabItem { Text(tab.rawValue) }
                                .tag(tab)
                            }
                        }
                        .tabsBelowTitle()
                    }
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("No speech synthesizer").font(.title2)
                        if !model.snapshot.isEnabled {
                            Text("Turn on the Speech Synthesizer in Settings > Emulator.")
                        }
                        if !model.snapshot.isROMLoaded {
                            Text("Add MAME's ti99_speech.zip to the ROMs folder (Settings > ROMs).")
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }
            .padding(20.0)
            .font(.body.monospaced())
        }
        // Set here: a value set inside the TabView's pages doesn't reach the menu
        .focusedSceneValue(\.textFinder, model.selectedTab == .log ? model.logFinder : nil)
    }
}


/// A fixed-width flag that is bold when on, so the strip never shifts.
private struct SpeechFlag: View {
    let label: String
    let isOn: Bool
    let help: String

    var body: some View {
        Text(label)
            .fontWeight(isOn ? .bold : .regular)
            .foregroundStyle(isOn ? .primary : .tertiary)
            .help(help + (isOn ? ": on" : ": off"))
    }
}


private struct SpeechStatusStrip: View {
    let model: SpeechViewModel

    private static let frameLabels = ["E", "P"] + (1...10).map { "K\($0)" }

    var body: some View {
        let s = model.snapshot
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 16) {
                SpeechFlag(label: "TS", isOn: s.talkStatus, help: "Talk Status")
                SpeechFlag(label: "BL", isOn: s.bufferLow, help: "Buffer Low: FIFO at most half full")
                SpeechFlag(label: "BE", isOn: s.bufferEmpty, help: "Buffer Empty")
                Text(model.mode)
                    .frame(width: 130, alignment: .leading)
                Text(String(format: "VSM >%04X", s.vsmAddress))
                    .help("The speech ROM's address counter")
                Text(model.phrase ?? (s.speakExternal ? "(external data)" : ""))
                    .lineLimit(1)
                    .frame(width: 200, alignment: .leading)
                    .help(s.speakStartAddress.map { String(format: "The last Speak started at VSM >%04X", $0) } ?? "")
                Spacer()
                Toggle("Mute", isOn: Binding(get: { model.isMuted }, set: { model.isMuted = $0 }))
                    .toggleStyle(.button)
                    .help("Silence speech in what you hear; the synthesizer runs on")
            }
            HStack(spacing: 4) {
                Text("FIFO").bold()
                ForEach(0..<16, id: \.self) { i in
                    Text(i < s.fifo.count ? String(format: "%02X", s.fifo[i]) : "··")
                        .foregroundStyle(i < s.fifo.count ? .primary : .tertiary)
                }
                Text("\(s.fifo.count)/16")
                    .foregroundStyle(.secondary)
                    .frame(width: 48, alignment: .trailing)
                if let pending = s.pendingCommand {
                    Text("Pending: " + (TMS5220Speech.commandNames[Int((pending & 0x70) >> 4)] ?? "?"))
                        .foregroundStyle(.secondary)
                        .help("A command waiting for speech to end")
                }
            }
            Grid(alignment: .trailing, horizontalSpacing: 10, verticalSpacing: 2) {
                GridRow {
                    Text("Frame").bold().gridCellAnchor(.leading)
                    ForEach(0..<12, id: \.self) { Text(Self.frameLabels[$0]).bold() }
                }
                GridRow {
                    Text("Index").foregroundStyle(.secondary).gridCellAnchor(.leading)
                    ForEach(0..<12, id: \.self) { i in
                        Text("\(s.frameIndices[i])")
                            .frame(minWidth: 24, alignment: .trailing)
                            .help("\(Self.frameLabels[i]) index \(s.frameIndices[i]) = \(s.frameValues[i])")
                    }
                }
            }
        }
    }
}


private struct SpeechScopeTab: View {
    let model: SpeechViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(model.isRunning ? "The last 0.5 s of output." : "Paused: the last output before the pause.")
                .foregroundStyle(.secondary)
            ScopeTrace(samples: model.scope, fullScale: 32767, floor: -32768, height: 140)
            Text("Energy (index 0–15), last 200 frames (5 s while speaking)")
                .foregroundStyle(.secondary)
            ScopeTrace(samples: model.energyHistory, fullScale: 15, height: 60)
            Text("Pitch (index 0–63, 0 = unvoiced)")
                .foregroundStyle(.secondary)
            ScopeTrace(samples: model.pitchHistory, fullScale: 63, height: 60)
        }
    }
}


private struct SpeechLogTab: View {
    @Bindable var model: SpeechViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                if model.isRecording {
                    Button("Stop", systemImage: "stop.fill") { model.stopRecording() }
                } else {
                    Button("Record", systemImage: "record.circle") { model.startRecording() }
                }
                Button("Clear") { model.clearLog() }
                Picker("", selection: $model.logFilter) {
                    ForEach(SpeechLogFilter.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Spacer()
                Text(model.logTotal > model.logEntries.count
                     ? "\(model.logEntries.count) of \(model.logTotal)" : "\(model.logEntries.count)")
                    .fixedSize()
                    .foregroundStyle(.secondary)
            }
            Table(model.filteredLogEntries, selection: model.logFinder.selection(Int.self)) {
                TableColumn("#") { Text(verbatim: "\($0.sequence)") }.width(56)
                TableColumn("ms") { Text(verbatim: String(format: "%.1f", $0.time)) }.width(64)
                TableColumn("PC") { entry in
                    Text(verbatim: entry.pc.map { ">\($0.hex())" } ?? (entry.isExplorer ? "Speak" : ""))
                }.width(48)
                TableColumn("Entry") { Text($0.text) }
            }
            .font(.body.monospaced())
            .textFind(model.logFinder) { [model] in
                model.filteredLogEntries.map { (AnyHashable($0.sequence), "\($0.pc.map { ">\($0.hex())" } ?? "") \($0.text)") }
            }
        }
    }
}


private struct SpeechVocabularyTab: View {
    @Bindable var model: SpeechViewModel

    var body: some View {
        let words = model.vocabulary
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                TextField("Search", text: $model.vocabularyFilter)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 220)
                Spacer()
                Text("\(words.count) of \(TMS5220Speech.shared.vocabulary.count) words")
                    .foregroundStyle(.secondary)
            }
            Table(words) {
                TableColumn("Word") { Text($0.word) }
                TableColumn("Address") { Text(verbatim: String(format: ">%04X", $0.address)) }.width(64)
                TableColumn("Bytes") { Text(verbatim: "\($0.length)") }.width(48)
                TableColumn("") { word in
                    Button("Speak") { model.speak(word) }
                        .disabled(!model.canSpeak)
                        .help("Load Address and Speak, as a program would. Only while running and idle; a program using speech may be confused by it.")
                }.width(64)
            }
            .font(.body.monospaced())
            if let message = model.speakMessage {
                Text(message).foregroundStyle(.secondary)
            }
        }
    }
}
