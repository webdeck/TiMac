//
//  PCodeView.swift
//  TiMac
//
//  The p-Code Explorer: the p-System's interpreter, the way the GPL Explorer shows the console's.
//  See docs/pcode-card.md.
//

import SwiftUI

struct PCodeView: View {
    private let model = AppModel.shared.pcodeViewModel

    // Each part reads only its own model values, so a refresh re-renders only what changed
    var body: some View {
        ZStack {
            HostingWindowFinder { window in
                if let window = window {
                    AppModel.shared.registerWindow(.pcodeExplorer, window.windowNumber)
                }
            }

            VStack(alignment: .leading) {
                HStack {
                    PCodeRunButtons(model: model)
                    PCodeLocationText(model: model)
                    Spacer()
                    PCodeFetchLight(model: model)
                }
                PCodeInstructions(model: model)
                Spacer().frame(height: 16)
                Text("Interpreter's workspace (>8380):").bold()
                PCodeWords(words: model.registers, label: { "R\($0)" }, help: Self.registerHelp)
                Spacer().frame(height: 16)
                Text("Stack, top first:").bold()
                PCodeWords(words: model.stack, label: { "+\($0 * 2)" }, help: [:])
                Spacer()
            }
            .font(.body.monospaced())
        }
        .padding(20.0)
    }

    private static let registerHelp = [
        8: "The p-code PC",
        9: "The current procedure's activation record",
        10: "The stack pointer",
        13: "Where the code is: >0000 CPU RAM, >8800 VDP RAM, >5BFC the card's GROMs, >98xx console GROMs",
    ]
}


private struct PCodeRunButtons: View {
    let model: PCodeViewModel

    var body: some View {
        if (model.isRunning) {
            Button { model.pause() } label: { RunButtonLabel(isPause: true) }
                .labelStyle(.iconOnly)
        } else {
            Button { model.resume() } label: { RunButtonLabel(isPause: false) }
                .labelStyle(.iconOnly)
        }
        Button("Step", systemImage: "forward.end.fill") { model.step() }
            .disabled(model.isRunning || !model.isCardOn)
            .labelStyle(.iconOnly)
            .help("Step: run until the interpreter fetches the next p-code instruction")
        Button("Step Over", systemImage: "forward.end.alt.fill") { model.stepOver() }
            .disabled(model.isRunning || !model.canStepOver)
            .labelStyle(.iconOnly)
            .help("Step Over: run a p-code call until it returns. Available at the fetch of a call; Step gets to a fetch")
    }
}


private struct PCodeLocationText: View {
    let model: PCodeViewModel

    var body: some View {
        Text(verbatim: [model.memoryName, model.procedure].filter { !$0.isEmpty }.joined(separator: ": "))
            .help("The memory the code is in, its segment and procedure, and the offset in the segment")
    }
}


private struct PCodeFetchLight: View {
    let model: PCodeViewModel

    var body: some View {
        HStack(spacing: 0.0) {
            Text("At Fetch").bold()
            Image(systemName: model.isAtFetch ? "circle.fill" : "circle")
                .foregroundColor(model.isAtFetch ? .green : .primary)
        }
        .help("Paused at >8300, where the interpreter fetches the next p-code instruction. Elsewhere the CPU is inside an instruction, an interrupt, or TMS9900 code.")
    }
}


/// The previous instruction, the current one, and what follows it in memory.
private struct PCodeInstructions: View {
    let model: PCodeViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            row(model.previousInstruction).foregroundColor(.gray)
            if (model.currentInstruction != nil) {
                row(model.currentInstruction).bold()
            } else {
                Text(model.isCardOn ? "The interpreter hasn't fetched a p-code instruction yet" : "The P-Code card is off (Settings > Emulator)")
                    .foregroundColor(.gray)
            }
            ForEach(0..<PCodeViewModel.followingLines, id: \.self) { i in
                row(i < model.following.count ? model.following[i] : nil)
            }
        }
    }

    private func row(_ line: PCodeInstructionDisplay?) -> some View {
        Text(verbatim: line.map { "\($0.address)  \($0.bytes)  \($0.text)" } ?? " ")
            .textSelection(.enabled)
    }
}


/// Words in hex, eight to a row.
private struct PCodeWords: View {
    let words: [UInt16]
    let label: (Int) -> String
    let help: [Int: String]

    var body: some View {
        Grid(alignment: .trailing, horizontalSpacing: 8, verticalSpacing: 4) {
            ForEach(0..<2, id: \.self) { row in
                GridRow {
                    ForEach(0..<8, id: \.self) { column in
                        let i = row * 8 + column
                        HStack(spacing: 4) {
                            Text(verbatim: label(i)).foregroundColor(help[i] == nil ? .gray : .primary).bold(help[i] != nil)
                            Text(verbatim: i < words.count ? words[i].hex() : "----")
                        }
                        .help(help[i] ?? "")
                    }
                }
            }
        }
    }
}
