//
//  SoundView.swift
//  TiMac
//
//  The Sound Explorer window: a channel strip (registers, meters, mute/solo, edits) above
//  Scope, SID and Log tabs.
//

import SwiftUI

struct SoundView: View {
    @Bindable private var model = AppModel.shared.soundViewModel

    var body: some View {
        ZStack {
            HostingWindowFinder { window in
                if let window = window {
                    AppModel.shared.registerWindow(.soundExplorer, window.windowNumber)
                }
            }

            VStack(alignment: .leading, spacing: 12) {
                SoundChannelStrip(model: model)
                ExplorerTabs(selection: $model.selectedTab,
                             tabs: SoundTab.allCases.filter { ($0 != .sid || model.sidEnabled) && ($0 != .forti || model.fortiEnabled) },
                             title: \.rawValue) { tab in
                    Group {
                        switch tab {
                        case .scope: SoundScopeTab(model: model)
                        case .sid: SoundSIDTab(model: model)
                        case .forti: SoundFORTiTab(model: model)
                        case .log: SoundLogTab(model: model)
                        }
                    }
                    .padding(12)
                }
            }
            .padding(20.0)
            .font(.body.monospaced())
        }
        // Set here: a value set inside the TabView's pages doesn't reach the menu
        .focusedSceneValue(\.textFinder, model.selectedTab == .log ? model.logFinder : nil)
    }
}


private struct SoundChannelStrip: View {
    let model: SoundViewModel

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
            GridRow {
                Text("Channel").bold()
                Text("").gridCellUnsizedAxes(.horizontal)
                Text("Period").bold()
                Text("Frequency").bold()
                Text("Atten.").bold()
                Text("Level").bold()
            }
            ForEach(model.channels) { channel in
                GridRow {
                    HStack(spacing: 4) {
                        Text(channel.name)
                            .foregroundStyle(model.isAudible(channel.id) ? .primary : .secondary)
                        // Always laid out, so the columns don't shift as the latch moves
                        Text("◀")
                            .foregroundStyle(.secondary)
                            .opacity(model.latch / 2 == channel.id ? 1 : 0)
                            .help("Latched register \(model.latch)")
                    }
                    HStack(spacing: 2) {
                        Toggle("M", isOn: Binding(get: { model.muted[channel.id] }, set: { _ in model.toggleMute(channel.id) }))
                            .toggleStyle(.button)
                            .help("Mute \(channel.name) (output only)")
                        Toggle("S", isOn: Binding(get: { model.solo == channel.id }, set: { _ in model.toggleSolo(channel.id) }))
                            .toggleStyle(.button)
                            .help("Solo \(channel.name) (output only)")
                    }
                    if channel.isNoise {
                        NoiseControls(model: model, control: channel.period)
                            .disabled(model.isRunning)
                            .gridCellColumns(2)
                    } else {
                        HStack(spacing: 2) {
                            Text(">")
                            HexField(value: Binding(get: { channel.period }, set: { model.setPeriod(channel.id, $0) }),
                                     isEditable: !model.isRunning)
                        }
                        Text(frequencyText(channel.period))
                            .frame(width: 170, alignment: .leading)
                    }
                    HStack(spacing: 2) {
                        Text(">")
                        HexField(value: Binding(get: { UInt8(channel.attenuation) }, set: { model.setAttenuation(channel.id, UInt16($0)) }),
                                 isEditable: !model.isRunning)
                        Text(SoundRegisters.attenuationText(channel.attenuation))
                            .foregroundStyle(.secondary)
                            .frame(width: 56, alignment: .leading)
                    }
                    ProgressView(value: channel.level)
                        .frame(width: 80)
                }
            }
        }
    }

    private func frequencyText(_ period: UInt16) -> String {
        let hz = SoundRegisters.frequency(period: period)
        let note = SoundRegisters.note(hz).map { "  \($0)" } ?? ""
        return String(format: "%.1f Hz", hz) + note
    }
}


private struct NoiseControls: View {
    let model: SoundViewModel
    let control: UInt16

    var body: some View {
        HStack(spacing: 8) {
            Picker("", selection: Binding(get: { control & 0x04 }, set: { model.setPeriod(3, (control & 0x03) | $0) })) {
                Text("Periodic").tag(UInt16(0))
                Text("White").tag(UInt16(4))
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            Picker("", selection: Binding(get: { control & 0x03 }, set: { model.setPeriod(3, (control & 0x04) | $0) })) {
                ForEach(0..<4) { rate in
                    Text(SoundRegisters.noiseRateText(UInt16(rate))).tag(UInt16(rate))
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
        }
    }
}


private struct SoundScopeTab: View {
    let model: SoundViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(model.isRunning
                 ? "Each channel's output, about 9 ms, from a rising edge. Mix leaves out muted channels"
                   + (model.sidEnabled ? "; SID is the SID Master 99, scaled to its peak" : "") + ". Pause to edit."
                 : "Paused: the last output before the pause. Edits write through the chip.")
                .foregroundStyle(.secondary)
            ForEach(Array(model.traces.enumerated()), id: \.offset) { index, trace in
                HStack(spacing: 8) {
                    Text(index < 4 ? SoundRegisters.channelNames[index] : "Mix")
                        .frame(width: 56, alignment: .leading)
                    ScopeTrace(samples: trace, fullScale: Double(model.fullScale) * (index < 4 ? 1 : 4))
                }
            }
            if (!model.sidTrace.isEmpty) {
                HStack(spacing: 8) {
                    Text("SID")
                        .frame(width: 56, alignment: .leading)
                    ScopeTrace(samples: model.sidTrace, fullScale: Double(model.sidScale), floor: -Double(model.sidScale))
                }
            }
        }
    }
}


/// A step plot of `samples` (0 at the bottom, `fullScale` at the top), green on black. Shared
/// with the Speech Explorer.
struct ScopeTrace<Sample: BinaryInteger>: View {
    let samples: [Sample]
    let fullScale: Double
    /// The value drawn at the bottom
    var floor: Double = 0
    var height: CGFloat = 48

    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.black.opacity(0.85)))
            guard samples.count > 1 else { return }
            let dx = size.width / CGFloat(samples.count - 1)
            func y(_ sample: Sample) -> CGFloat {
                let level = min(max((Double(sample) - floor) / (fullScale - floor), 0), 1)
                return size.height - 2 - CGFloat(level) * (size.height - 4)
            }
            var path = Path()
            path.move(to: CGPoint(x: 0, y: y(samples[0])))
            for i in 1..<samples.count where samples[i] != samples[i - 1] || i == samples.count - 1 {
                // A step: across at the old level, then up or down
                let x = CGFloat(i) * dx
                path.addLine(to: CGPoint(x: x, y: y(samples[i - 1])))
                path.addLine(to: CGPoint(x: x, y: y(samples[i])))
            }
            context.stroke(path, with: .color(.green), lineWidth: 1)
        }
        .frame(height: height)
    }
}


/// The FORTi card's four chips: each channel's registers as the CPU last wrote them, mute/solo,
/// and its scope trace.
private struct SoundFORTiTab: View {
    let model: SoundViewModel

    var body: some View {
        let editable = model.fortiEnabled && !model.isRunning
        VStack(alignment: .leading, spacing: 10) {
            Text("FORTi chips 1 and 3 play on the left, 2 and 4 on the right. " +
                 (model.isRunning ? "The registers as the CPU last wrote them; about 9 ms of each channel. Pause to edit." : "Edits write through the chip."))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            // 16 rows: more than the window shows
            ScrollView(.vertical) {
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
                GridRow {
                    Text("Chip").bold()
                    Text("Channel").bold()
                    Text("").gridCellUnsizedAxes(.horizontal)
                    Text("Period").bold()
                    Text("Atten.").bold()
                    Text("Output").bold()
                }
                ForEach(0..<4) { chip in
                    ForEach(model.fortiChannels[chip]) { channel in
                        let voice = chip * 4 + channel.id
                        GridRow {
                            Text(channel.id == 0 ? "\(chip + 1) (>84\(String(format: "%02X", 2 << chip)))" : "")
                            HStack(spacing: 4) {
                                Text(channel.name)
                                    .foregroundStyle(model.isFORTiAudible(voice) ? .primary : .secondary)
                                Text("◀")
                                    .foregroundStyle(.secondary)
                                    .opacity(model.fortiLatches[chip] / 2 == channel.id ? 1 : 0)
                                    .help("Latched register \(model.fortiLatches[chip])")
                            }
                            HStack(spacing: 2) {
                                Toggle("M", isOn: Binding(get: { model.fortiMuted[voice] }, set: { _ in model.toggleFORTiMute(voice) }))
                                    .toggleStyle(.button)
                                    .help("Mute FORTi chip \(chip + 1) \(channel.name) (output only)")
                                Toggle("S", isOn: Binding(get: { model.fortiSolo == voice }, set: { _ in model.toggleFORTiSolo(voice) }))
                                    .toggleStyle(.button)
                                    .help("Solo FORTi chip \(chip + 1) \(channel.name) (output only)")
                            }
                            HStack(spacing: 2) {
                                Text(">").fixedSize()
                                if channel.isNoise {
                                    HexField(value: Binding(get: { UInt8(channel.period) }, set: { model.setFORTiRegister(chip, 6, UInt16($0)) }),
                                             isEditable: editable)
                                    Text((channel.period & 4 != 0 ? "White " : "Periodic ") + SoundRegisters.noiseRateText(channel.period & 3))
                                        .foregroundStyle(.secondary)
                                        .frame(width: 130, alignment: .leading)
                                } else {
                                    HexField(value: Binding(get: { channel.period }, set: { model.setFORTiRegister(chip, channel.id * 2, $0) }),
                                             isEditable: editable)
                                    Text(String(format: "%.1f Hz", SoundRegisters.frequency(period: channel.period)))
                                        .foregroundStyle(.secondary)
                                        .frame(width: 130, alignment: .leading)
                                }
                            }
                            HStack(spacing: 2) {
                                Text(">").fixedSize()
                                HexField(value: Binding(get: { UInt8(channel.attenuation) }, set: { model.setFORTiRegister(chip, channel.id * 2 + 1, min(UInt16($0), 15)) }),
                                         isEditable: editable)
                                Text(SoundRegisters.attenuationText(channel.attenuation))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 56, alignment: .leading)
                            }
                            ScopeTrace(samples: model.fortiTraces.count == 4 ? model.fortiTraces[chip][channel.id] : [],
                                       fullScale: Double(model.fullScale), height: 18)
                                .frame(minWidth: 160)
                        }
                    }
                }
            }
            }
        }
    }
}


/// The SID Master 99's SID: each voice's registers as the CPU last wrote them, mute/solo, the
/// filter and volume, and voice 3's oscillator and envelope as the chip reads them back.
private struct SoundSIDTab: View {
    let model: SoundViewModel

    var body: some View {
        let regs = model.sidRegisters
        let editable = model.sidEnabled && !model.isRunning
        VStack(alignment: .leading, spacing: 10) {
            Text(model.sidEnabled
                 ? "SID Master 99, \(model.sidChip.title), \(model.sidSelected ? "selected" : "deselected (CRU >1000 or above)"). " +
                   (model.isRunning ? "The registers as the CPU last wrote them. Pause to edit." : "Edits write through the card.")
                 : "The SID Master 99 is off (Settings > Emulator).")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                GridRow {
                    Text("Voice").bold()
                    Text("").gridCellUnsizedAxes(.horizontal)
                    Text("Freq.").bold()
                    Text("").gridCellUnsizedAxes(.horizontal)
                    Text("Pulse").bold()
                    Text("AD").bold()
                    Text("SR").bold()
                    Text("Control").bold()
                }
                ForEach(0..<3) { voice in
                    let base = voice * 7
                    GridRow {
                        Text("Voice \(voice + 1)")
                            .foregroundStyle(model.isSIDAudible(voice) ? .primary : .secondary)
                        HStack(spacing: 2) {
                            Toggle("M", isOn: Binding(get: { model.sidMuted[voice] }, set: { _ in model.toggleSIDMute(voice) }))
                                .toggleStyle(.button)
                                .help("Mute SID voice \(voice + 1) (its waveform only: it still drives sync and ring)")
                            Toggle("S", isOn: Binding(get: { model.sidSolo == voice }, set: { _ in model.toggleSIDSolo(voice) }))
                                .toggleStyle(.button)
                                .help("Solo SID voice \(voice + 1)")
                        }
                        .disabled(!model.sidEnabled)
                        HStack(spacing: 2) {
                            Text(">")
                            HexField(value: Binding(get: { UInt16(regs[base]) | UInt16(regs[base + 1]) << 8 },
                                                    set: { model.setSIDWord(base, $0) }), isEditable: editable)
                        }
                        Text(frequencyText(SIDRegisters.frequency(regs, voice: voice)))
                            .frame(width: 150, alignment: .leading)
                        HStack(spacing: 2) {
                            Text(">")
                            HexField(value: Binding(get: { UInt16(regs[base + 2]) | UInt16(regs[base + 3] & 0x0f) << 8 },
                                                    set: { model.setSIDWord(base + 2, $0) }), isEditable: editable)
                            Text(String(format: "%5.1f%%", SIDRegisters.pulseWidth(regs, voice: voice)))
                                .foregroundStyle(.secondary)
                        }
                        registerField(base + 5, regs, editable)
                            .help(SIDRegisters.attackDecayText(regs[base + 5]))
                        registerField(base + 6, regs, editable)
                            .help(SIDRegisters.sustainReleaseText(regs[base + 6]))
                        HStack(spacing: 2) {
                            Text(">")
                            HexField(value: Binding(get: { regs[base + 4] }, set: { model.setSIDRegister(base + 4, $0) }),
                                     isEditable: editable)
                            Text(SIDRegisters.controlText(regs[base + 4]))
                                .foregroundStyle(.secondary)
                                .frame(width: 220, alignment: .leading)
                        }
                    }
                }
            }
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                GridRow {
                    Text("Cutoff").bold()
                    HStack(spacing: 2) {
                        Text(">")
                        HexField(value: Binding(get: { UInt16(SIDRegisters.cutoff(regs)) }, set: { model.setSIDWord(0x15, $0 & 0x07ff) }),
                                 isEditable: editable)
                    }
                    Text("Resonance, routing").bold()
                    registerField(0x17, regs, editable)
                    Text(SIDRegisters.routingText(regs[0x17]))
                        .foregroundStyle(.secondary)
                }
                GridRow {
                    Text("Mode, volume").bold()
                    registerField(0x18, regs, editable)
                    Text(SIDRegisters.modeVolumeText(regs[0x18]))
                        .foregroundStyle(.secondary)
                        .gridCellColumns(3)
                }
                GridRow {
                    Text("Oscillator 3").bold()
                    Text(verbatim: ">\(String(format: "%02X", model.sidOscillator3))")
                    Text("Envelope 3").bold()
                    Text(verbatim: ">\(String(format: "%02X", model.sidEnvelope3))")
                    ProgressView(value: Double(model.sidEnvelope3) / 255)
                        .frame(width: 80)
                }
            }
        }
    }

    private func registerField(_ register: Int, _ regs: [UInt8], _ editable: Bool) -> some View {
        HStack(spacing: 2) {
            Text(">")
            HexField(value: Binding(get: { regs[register] }, set: { model.setSIDRegister(register, $0) }), isEditable: editable)
        }
    }

    private func frequencyText(_ hz: Double) -> String {
        String(format: "%.1f Hz", hz) + (SoundRegisters.note(hz).map { "  \($0)" } ?? "")
    }
}


extension SoundLog.Entry: Identifiable {
    var id: Int { sequence }
}


private struct SoundLogTab: View {
    @Bindable var model: SoundViewModel

    var body: some View {
        let entries = model.filteredLogEntries
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                if model.isRecording {
                    Button("Stop", systemImage: "stop.fill") { model.stopRecording() }
                } else {
                    Button("Record", systemImage: "record.circle") { model.startRecording() }
                }
                Button("Clear") { model.clearLog() }
                Picker("Channel:", selection: $model.logChannel) {
                    Text("All").tag(Int?.none)
                    ForEach(0..<4) { Text(SoundRegisters.channelNames[$0]).tag(Int?.some($0)) }
                    Text("SID").tag(Int?.some(SoundViewModel.sidLogChannel))
                    Text("FORTi").tag(Int?.some(SoundViewModel.fortiLogChannel))
                }
                .fixedSize()
                Spacer()
                Text(model.logTotal > model.logEntries.count
                     ? "\(model.logEntries.count) of \(model.logTotal)" : "\(model.logEntries.count)")
                    .fixedSize()
                    .foregroundStyle(.secondary)
            }
            Table(entries, selection: model.logFinder.selection(Int.self)) {
                TableColumn("#") { Text(verbatim: "\($0.sequence)") }.width(56)
                TableColumn("ms") { Text(verbatim: String(format: "%.1f", $0.time)) }.width(64)
                TableColumn("PC") { Text(verbatim: $0.pc.map { ">\($0.hex())" } ?? "Edit") }.width(48)
                TableColumn("Byte") { Text(verbatim: ">\($0.byte.hex())") }.width(36)
                TableColumn("Write") { Text($0.writeText) }
            }
            .font(.body.monospaced())
            .textFind(model.logFinder) { [model] in
                model.filteredLogEntries.map {
                    (AnyHashable($0.sequence), "\($0.pc.map { ">\($0.hex())" } ?? "Edit") >\($0.byte.hex()) \($0.writeText)")
                }
            }
        }
    }
}
