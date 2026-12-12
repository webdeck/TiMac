//
//  SoundViewModel.swift
//  TiMac
//
//  The Sound Explorer: the TMS9919's registers as the CPU last wrote them, mute/solo,
//  register edits, a scope of each channel's output, and the write log (SoundLog).
//

import Foundation

struct SoundChannel: Equatable, Identifiable {
    var id: Int
    /// Tone period (10 bits), or for the noise channel its control register (3 bits)
    var period: UInt16
    var attenuation: UInt16

    var isNoise: Bool { id == 3 }
    var name: String { SoundRegisters.channelNames[id] }
    /// 0 (off) to 1 (full volume)
    var level: Double { Double(15 - min(attenuation, 15)) / 15 }
}


enum SoundTab: String, CaseIterable, Identifiable {
    case scope = "Scope"
    case log = "Log"

    var id: String { rawValue }
}


@MainActor
@Observable
final class SoundViewModel: RefreshableViewModel {
    /// Ticks of the chip clock (about 223.7 kHz) the scope shows: about 9 ms
    static let scopeTicks = 2048

    private(set) var channels: [SoundChannel] = (0..<4).map { SoundChannel(id: $0, period: 0, attenuation: 15) }
    private(set) var latch = 0
    private(set) var isRunning = false
    var selectedTab: SoundTab = .scope {
        didSet { refresh() }
    }

    // Mute/solo: output only, not saved
    private(set) var muted = [false, false, false, false]
    private(set) var solo: Int? = nil

    /// Tones 1-3, noise, then the mix (muted channels left out), each `scopeTicks` long, triggered on a rising edge
    private(set) var traces: [[UInt16]] = []
    /// The level of one channel at full volume
    private(set) var fullScale: UInt16 = 1

    // The log
    private(set) var isRecording = false
    private(set) var logEntries: [SoundLog.Entry] = []
    private(set) var logTotal = 0
    /// nil: every channel
    var logChannel: Int? = nil
    /// Find in the log
    @ObservationIgnored let logFinder = TextFinder()

    init() {
        // Fields show real values from the first render: a focused field commits what it shows
        refresh()
    }

    func toggleMute(_ channel: Int) {
        muted[channel].toggle()
        applyOutputEnabled()
    }

    func toggleSolo(_ channel: Int) {
        solo = (solo == channel) ? nil : channel
        applyOutputEnabled()
    }

    func isAudible(_ channel: Int) -> Bool {
        solo.map { $0 == channel } ?? !muted[channel]
    }

    private func applyOutputEnabled() {
        TMS9919Sound.shared.outputEnabled = (0..<4).map(isAudible)
    }

    /// Writes the register through the chip, as a program would; an unchanged value (a field
    /// left without an edit) writes nothing.
    func setPeriod(_ channel: Int, _ value: UInt16) {
        write(channel * 2, value)
    }

    func setAttenuation(_ channel: Int, _ value: UInt16) {
        write(channel * 2 + 1, min(value, 15))
    }

    private func write(_ register: Int, _ value: UInt16) {
        let sound = TMS9919Sound.shared
        guard sound.shadowSnapshot().registers[register] != value & TMS9919Sound.registerMask(register) else { return }
        sound.writeRegister(register, value)
        refresh()
    }

    func startRecording() {
        SoundLog.shared.start()
        refresh()
    }

    func stopRecording() {
        SoundLog.shared.stop()
        refresh()
    }

    func clearLog() {
        SoundLog.shared.clear()
        refresh()
    }

    var filteredLogEntries: [SoundLog.Entry] {
        guard let channel = logChannel else { return logEntries }
        return logEntries.filter { $0.register / 2 == channel }
    }

    func refresh() {
        let (registers, latch) = TMS9919Sound.shared.shadowSnapshot()
        update(\.channels, to: (0..<4).map { SoundChannel(id: $0, period: registers[$0 * 2], attenuation: registers[$0 * 2 + 1]) })
        update(\.latch, to: latch)
        update(\.isRunning, to: TMS9900CPU.shared.isRunning)

        let log = SoundLog.shared
        update(\.isRecording, to: log.isRecording)
        switch selectedTab {
        case .log:
            // Copy the entries only when there are new ones
            let total = log.total
            if (total != logTotal) || (total == 0 && !logEntries.isEmpty) {
                let (entries, newTotal) = log.snapshot()
                update(\.logEntries, to: entries)
                update(\.logTotal, to: newTotal)
            }
        case .scope:
            let (samples, fullScale) = TMS9919Sound.shared.scopeSnapshot()
            let mix = (0..<samples[0].count).map { i in
                (0..<4).reduce(UInt16(0)) { $0 &+ (isAudible($1) ? samples[$1][i] : 0) }
            }
            update(\.traces, to: (samples + [mix]).map(Self.triggered))
            update(\.fullScale, to: max(fullScale, 1))
        }
    }

    /// The last `scopeTicks` that start on a rising edge, so a steady tone stands still;
    /// the newest `scopeTicks` when there's no edge.
    static func triggered(_ samples: [UInt16]) -> [UInt16] {
        let last = samples.count - scopeTicks
        guard last > 0 else { return samples }
        var start = last
        for i in stride(from: last, to: 0, by: -1) where samples[i] > samples[i - 1] {
            start = i
            break
        }
        return Array(samples[start..<start + scopeTicks])
    }
}
