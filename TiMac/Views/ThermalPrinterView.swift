//
//  ThermalPrinterView.swift
//  TiMac
//
//  The Thermal Printer window: where jobs go, the feed button, and the paper roll.
//

import SwiftUI

struct ThermalPrinterView: View {
    @Bindable private var model = AppModel.shared.thermalPrinterViewModel

    var body: some View {
        ZStack {
            HostingWindowFinder { window in
                if let window = window {
                    AppModel.shared.registerWindow(.thermalPrinter, window.windowNumber)
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Picker("Print to", selection: Binding(get: { model.output.printerName ?? "" },
                                                          set: { model.setPrinterName($0.isEmpty ? nil : $0) })) {
                        Text("PDF files").tag("")
                        ForEach(model.printerNames, id: \.self) { Text($0).tag($0) }
                    }
                    .fixedSize()
                    if (model.output.printerName == nil) {
                        Text(model.output.pdfFolderPath.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "no folder")
                            .foregroundStyle(.secondary)
                        Button("Folder…") { model.choosePDFFolder() }
                    }
                    Spacer()
                    Text("Job ends after")
                    TextField("", value: Binding(get: { model.output.idleSeconds }, set: { model.setIdleSeconds($0) }),
                              format: .number)
                        .frame(width: 40)
                    Text("s idle")
                }
                HStack {
                    FeedButton(model: model)
                    Button("Print Now") { model.printNow() }
                    Button("Discard Job") { model.discard() }
                    Spacer()
                    Picker("Zoom", selection: $model.zoom) {
                        Text("1×").tag(1.0)
                        Text("2×").tag(2.0)
                        Text("3×").tag(3.0)
                    }
                    .pickerStyle(.segmented)
                    .fixedSize()
                }
                .disabled(!model.isFitted)
                Text(model.isFitted ? (model.message ?? model.status)
                                    : "The Thermal Printer isn't attached: turn it on in Settings > Emulator.")
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                PaperView(model: model)
            }
            .padding()
        }
    }
}

/// Held down, it holds the printer's paper-feed button (as End does in the emulator window).
private struct FeedButton: View {
    let model: ThermalPrinterViewModel
    @State private var isPressed = false

    var body: some View {
        Text("Paper Feed")
            .padding(.horizontal, 10)
            .padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 5).fill(isPressed ? Color.accentColor.opacity(0.5) : Color.secondary.opacity(0.2)))
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    if (!isPressed) { isPressed = true; model.setFeedPressed(true) }
                }
                .onEnded { _ in
                    isPressed = false
                    model.setFeedPressed(false)
                })
            .help("Hold to feed paper (or hold End in the emulator window)")
            .accessibilityElement()
            .accessibilityLabel("Paper Feed")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction {
                // VoiceOver and automation: a half-second press
                model.setFeedPressed(true)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { model.setFeedPressed(false) }
            }
    }
}

/// The strip at its printed size × zoom (120 dpi across, 72 dpi down), scrolled to the newest row.
private struct PaperView: View {
    let model: ThermalPrinterViewModel

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView([.vertical, .horizontal]) {
                VStack(spacing: 0) {
                    if let strip = model.strip {
                        Image(decorative: strip, scale: 1)
                            .resizable()
                            .interpolation(.none)
                            .frame(width: CGFloat(strip.width) * 72 / ThermalPaper.horizontalDPI * model.zoom,
                                   height: CGFloat(strip.height) * 72 / ThermalPaper.verticalDPI * model.zoom)
                    }
                    Color.clear.frame(height: 1).id("end")
                }
                .frame(maxWidth: .infinity)
                .background(Color.white)
            }
            .border(Color.gray.opacity(0.5))
            .overlay(alignment: .topTrailing) {
                if (model.strip != nil) {
                    Text(model.isJob ? "Printing" : "Last job")
                        .font(.caption)
                        .padding(4)
                        .foregroundStyle(.secondary)
                }
            }
            .onChange(of: model.generation) { proxy.scrollTo("end", anchor: .bottom) }
        }
    }
}
