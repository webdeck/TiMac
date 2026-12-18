//
//  SoundViewModel.swift
//  TiMac
//
//  The Sound Explorer: the TMS9919's registers as the CPU last wrote them, mute/solo,
//  register edits, a scope of each channel's output, the SID Master 99's SID, and the write log (SoundLog).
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
    case sid = "SID"
    case forti = "FORTi"
    case log = "Log"

    var id: String { rawValue }
}


@MainActor
@Observable
final class SoundViewModel: RefreshableViewModel {
    /// Ticks of the chip clock (about 223.7 kHz) the scope shows: about 9 ms
    static let scopeTicks = 2048
    /// The SID's samples (48 kHz) over the same span
    static let sidScopeSamples = 440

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
    /// The SID's output over the same span, from a rising zero crossing; empty when the card is off
    private(set) var sidTrace: [Int16] = []
    /// The SID trace's top (and, negated, bottom): its peak, at least 1/16 of full scale so silence stays flat
    private(set) var sidScale: Int = 2048

    // The log
    private(set) var isRecording = false
    private(set) var logEntries: [SoundLog.Entry] = []
    private(set) var logTotal = 0
    /// nil: every channel; `sidLogChannel`: the SID's writes
    var logChannel: Int? = nil
    static let sidLogChannel = 4
    static let fortiLogChannel = 5

    // The FORTi card: its chips 1-4 as the CPU last wrote them, and each channel's scope trace
    private(set) var fortiEnabled = false
    private(set) var fortiChannels: [[SoundChannel]] = (0..<4).map { _ in (0..<4).map { SoundChannel(id: $0, period: 0, attenuation: 15) } }
    private(set) var fortiLatches = [0, 0, 0, 0]
    /// [chip][channel], each `scopeTicks` long, triggered on a rising edge
    private(set) var fortiTraces: [[[UInt16]]] = []
    // Mute/solo per FORTi voice (chip * 4 + channel): output only, not saved
    private(set) var fortiMuted = [Bool](repeating: false, count: 16)
    private(set) var fortiSolo: Int? = nil

    // The SID Master 99: its registers as the CPU last wrote them
    private(set) var sidEnabled = false
    private(set) var sidSelected = true
    private(set) var sidChip = SIDMaster99.Chip.mos6581
    private(set) var sidRegisters = [UInt8](repeating: 0, count: SIDMaster99.registerCount)
    private(set) var sidOscillator3: UInt8 = 0
    private(set) var sidEnvelope3: UInt8 = 0
    // Mute/solo per SID voice: output only, not saved
    private(set) var sidMuted = [false, false, false]
    private(set) var sidSolo: Int? = nil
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

    func toggleFORTiMute(_ voice: Int) {
        fortiMuted[voice].toggle()
        applyFORTiOutputEnabled()
    }

    func toggleFORTiSolo(_ voice: Int) {
        fortiSolo = (fortiSolo == voice) ? nil : voice
        applyFORTiOutputEnabled()
    }

    func isFORTiAudible(_ voice: Int) -> Bool {
        fortiSolo.map { $0 == voice } ?? !fortiMuted[voice]
    }

    private func applyFORTiOutputEnabled() {
        for chip in 0..<4 {
            TMS9919Sound.shared.setOutputEnabled((0..<4).map { isFORTiAudible(chip * 4 + $0) }, chip: chip + 1)
        }
    }

    /// Writes a FORTi chip's (0-3) register through the chip; an unchanged value writes nothing.
    func setFORTiRegister(_ chip: Int, _ register: Int, _ value: UInt16) {
        let sound = TMS9919Sound.shared
        guard fortiEnabled,
              sound.shadowSnapshot(chip: chip + 1).registers[register] != value & TMS9919Sound.registerMask(register) else { return }
        sound.writeRegister(register, value, chip: chip + 1)
        refresh()
    }

    func toggleSIDMute(_ voice: Int) {
        sidMuted[voice].toggle()
        SIDMaster99.shared.setVoiceEnabled((0..<3).map(isSIDAudible))
    }

    func toggleSIDSolo(_ voice: Int) {
        sidSolo = (sidSolo == voice) ? nil : voice
        SIDMaster99.shared.setVoiceEnabled((0..<3).map(isSIDAudible))
    }

    func isSIDAudible(_ voice: Int) -> Bool {
        sidSolo.map { $0 == voice } ?? !sidMuted[voice]
    }

    /// Writes a SID register through the card, as a program would; an unchanged value writes nothing.
    func setSIDRegister(_ register: Int, _ value: UInt8) {
        let sid = SIDMaster99.shared
        guard sid.isEnabled, sid.shadowSnapshot()[register] != value else { return }
        sid.writeRegister(register, value)
        refresh()
    }

    /// A voice's frequency (16 bits, low register first), pulse width (12 bits) or the filter cutoff (11 bits)
    func setSIDWord(_ lowRegister: Int, _ value: UInt16) {
        switch lowRegister {
        case 0x15:
            setSIDRegister(0x15, UInt8(value & 0x07))
            setSIDRegister(0x16, UInt8((value >> 3) & 0xff))
        default:
            let value = lowRegister % 7 == 2 ? value & 0x0fff : value
            setSIDRegister(lowRegister, UInt8(value & 0xff))
            setSIDRegister(lowRegister + 1, UInt8(value >> 8))
        }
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
        if (channel == Self.sidLogChannel) {
            return logEntries.filter { $0.chip == .sid }
        }
        if (channel == Self.fortiLogChannel) {
            return logEntries.filter { $0.chip == .forti }
        }
        return logEntries.filter { $0.chip == .sound && $0.register / 2 == channel }
    }

    func refresh() {
        let (registers, latch) = TMS9919Sound.shared.shadowSnapshot()
        update(\.channels, to: (0..<4).map { SoundChannel(id: $0, period: registers[$0 * 2], attenuation: registers[$0 * 2 + 1]) })
        update(\.latch, to: latch)
        update(\.isRunning, to: TMS9900CPU.shared.isRunning)
        let sid = SIDMaster99.shared
        update(\.sidEnabled, to: sid.isEnabled)
        if (!sid.isEnabled && selectedTab == .sid) {
            // The SID tab is hidden while the card is off
            selectedTab = .scope
            return
        }
        update(\.fortiEnabled, to: FORTi.shared.isEnabled)
        if (!fortiEnabled && selectedTab == .forti) {
            // The FORTi tab is hidden while the card is off
            selectedTab = .scope
            return
        }
        update(\.sidSelected, to: sid.isSelected)
        update(\.sidChip, to: sid.chip)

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
        case .sid:
            update(\.sidRegisters, to: sid.shadowSnapshot())
            let (oscillator, envelope) = sid.voice3Readback()
            update(\.sidOscillator3, to: oscillator)
            update(\.sidEnvelope3, to: envelope)
        case .forti:
            let sound = TMS9919Sound.shared
            let shadows = (1...4).map { sound.shadowSnapshot(chip: $0) }
            update(\.fortiChannels, to: shadows.map { shadow in
                (0..<4).map { SoundChannel(id: $0, period: shadow.registers[$0 * 2], attenuation: shadow.registers[$0 * 2 + 1]) }
            })
            update(\.fortiLatches, to: shadows.map(\.latch))
            update(\.fortiTraces, to: (1...4).map { sound.scopeSnapshot(chip: $0).channels.map(Self.triggered) })
            update(\.fullScale, to: max(sound.scopeSnapshot().fullScale, 1))
        case .scope:
            let (samples, fullScale) = TMS9919Sound.shared.scopeSnapshot()
            let mix = (0..<samples[0].count).map { i in
                (0..<4).reduce(UInt16(0)) { $0 &+ (isAudible($1) ? samples[$1][i] : 0) }
            }
            update(\.traces, to: (samples + [mix]).map(Self.triggered))
            update(\.fullScale, to: max(fullScale, 1))
            let sid = SIDMaster99.shared
            let sidTrace = sid.isEnabled ? Self.triggered(sid.scopeSnapshot()) : []
            update(\.sidTrace, to: sidTrace)
            update(\.sidScale, to: max(2048, sidTrace.map { abs(Int($0)) }.max() ?? 0))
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

    /// The last `sidScopeSamples` that start where the output rises through zero; the newest when none does.
    static func triggered(_ samples: [Int16]) -> [Int16] {
        let last = samples.count - sidScopeSamples
        guard last > 0 else { return samples }
        var start = last
        for i in stride(from: last, to: 0, by: -1) where samples[i - 1] < 0 && samples[i] >= 0 {
            start = i
            break
        }
        return Array(samples[start..<start + sidScopeSamples])
    }
}
