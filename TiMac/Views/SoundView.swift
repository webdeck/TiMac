//
//  SoundView.swift
//  TiMac
//
//  The Sound Explorer window: a channel strip (registers, meters, mute/solo, edits) above
//  Scope and Log tabs.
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
                TabView(selection: $model.selectedTab) {
                    ForEach(SoundTab.allCases) { tab in
                        Group {
                            // Only the tab on screen renders
                            if (model.selectedTab == tab) {
                                switch tab {
                                case .scope: SoundScopeTab(model: model)
                                case .log: SoundLogTab(model: model)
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
                 ? "Each channel's output, about 9 ms, from a rising edge. Mix leaves out muted channels. Pause to edit."
                 : "Paused: the last output before the pause. Edits write through the chip.")
                .foregroundStyle(.secondary)
            ForEach(Array(model.traces.enumerated()), id: \.offset) { index, trace in
                HStack(spacing: 8) {
                    Text(index < 4 ? SoundRegisters.channelNames[index] : "Mix")
                        .frame(width: 56, alignment: .leading)
                    ScopeTrace(samples: trace, fullScale: Double(model.fullScale) * (index < 4 ? 1 : 4))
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
                TableColumn("Write") { Text(SoundRegisters.describe(register: $0.register, value: $0.value)) }
            }
            .font(.body.monospaced())
            .textFind(model.logFinder) { [model] in
                model.filteredLogEntries.map {
                    (AnyHashable($0.sequence), "\($0.pc.map { ">\($0.hex())" } ?? "Edit") >\($0.byte.hex()) \(SoundRegisters.describe(register: $0.register, value: $0.value))")
                }
            }
        }
    }
}
