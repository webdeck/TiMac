//
//  GPLView.swift
//  TiMac
//
//  The GPL Explorer: the console ROM's GPL interpreter, the way the CPU Explorer shows the CPU.
//  See docs/gpl-explorer.md.
//

import SwiftUI

struct GPLView: View {
    private let model = AppModel.shared.gplViewModel

    // Each part reads only its own model values, so a refresh re-renders only what changed
    var body: some View {
        ZStack {
            HostingWindowFinder { window in
                if let window = window {
                    AppModel.shared.registerWindow(.gplExplorer, window.windowNumber)
                }
            }

            HStack(alignment: .top) {
                VStack(alignment: .leading) {
                    HStack {
                        GPLLabel(text: "GPL PC:", help: "The GROM address of the GPL instruction about to be fetched (editable while paused here) or in progress")
                        GPLPCField(model: model)
                        GPLRunButtons(model: model)
                        Spacer()
                        GPLFetchLight(model: model)
                    }

                    GPLInstructions(model: model)

                    Spacer().frame(height: 16)

                    HStack {
                        Text("STATUS:").bold()
                        GPLByteField(model: model, value: \.status)
                        Spacer().frame(width: 10)
                        GPLStatusBits(model: model)
                        Spacer()
                    }

                    Spacer().frame(height: 16)

                    GPLStatusBlock(model: model)

                    Spacer().frame(height: 16)

                    GPLStacks(model: model)

                    Spacer().frame(height: 16)

                    Text("Workspace (>83E0):").bold()
                    GPLRegisters(model: model)

                    Spacer().frame(height: 16)

                    GPLFloatingPoint(model: model)
                }

                Spacer()
            }
            .padding(20.0)
            .font(.body.monospaced())
        }
        .padding(20.0)
    }
}


/// Editable while paused at the interpreter's fetch.
private struct GPLPCField: View {
    let model: GPLViewModel

    var body: some View {
        HexField(value: Binding(get: { model.gplPC }, set: { model.gplPC = $0 }),
                 isEditable: model.isAtFetch)
            .opacity(model.hasGPLPC ? 1 : 0.4)
    }
}


/// One of the model's Status Block bytes, editable while paused.
private struct GPLByteField: View {
    let model: GPLViewModel
    let value: ReferenceWritableKeyPath<GPLViewModel, UInt8>

    var body: some View {
        HexField(value: Binding(get: { model[keyPath: value] }, set: { model[keyPath: value] = $0 }),
                 isEditable: !model.isRunning)
    }
}


private struct GPLRunButtons: View {
    let model: GPLViewModel

    var body: some View {
        if (model.isRunning) {
            Button {
                model.pause()
            } label: { RunButtonLabel(isPause: true) }
            .labelStyle(.iconOnly)
        }
        else {
            Button {
                model.resume()
            } label: { RunButtonLabel(isPause: false) }
            .labelStyle(.iconOnly)
        }
        Button("Step", systemImage: "forward.end.fill") {
            model.step()
        }
        .disabled(model.isRunning)
        .labelStyle(.iconOnly)
        .help("Step: run until the interpreter fetches the next GPL instruction")
        Button("Step Over", systemImage: "forward.end.alt.fill") {
            model.stepOver()
        }
        .disabled(model.isRunning || !model.canStepOver)
        .labelStyle(.iconOnly)
        .help("Step Over: run a GPL CALL until it returns")
    }
}


private struct GPLFetchLight: View {
    let model: GPLViewModel

    var body: some View {
        HStack(spacing: 0.0) {
            GPLLabel(text: "At Fetch", help: "Paused at >0078, where the interpreter fetches the next GPL instruction. Elsewhere the CPU is inside a GPL instruction, an interrupt, or a program outside the interpreter.")
            Image(systemName: model.isAtFetch ? "circle.fill" : "circle")
                .foregroundColor(model.isAtFetch ? .green : .primary)
        }
    }
}


/// The previous and current GPL instructions.
private struct GPLInstructions: View {
    let model: GPLViewModel

    var body: some View {
        HStack {
            if let previous = model.previousInstruction {
                Text(verbatim: previous.address).bold()
                Text(verbatim: previous.bytes)
                Text(verbatim: previous.text)
                InstructionLocation(location: previous.location)
            }
            else {
                Text(" ")
                Spacer()
            }
        }
        .foregroundColor(.gray)

        HStack {
            if let current = model.currentInstruction {
                Text(verbatim: current.address).bold()
                Text(verbatim: current.bytes).foregroundColor(.gray)
                Text(verbatim: current.text)
                InstructionLocation(location: current.location)
            }
            else {
                Text("The interpreter hasn't fetched a GPL instruction yet").foregroundColor(.gray)
                Spacer()
            }
        }

        InstructionSource(line: model.sourceLine)
    }
}


private struct GPLStatusBits: View {
    let model: GPLViewModel

    private static let bits: [(label: String, mask: UInt8)] =
        [("H", 0x80), ("GT", 0x40), ("COND", 0x20), ("CARRY", 0x10), ("OVF", 0x08)]

    var body: some View {
        HStack {
            ForEach(Self.bits, id: \.label) { bit in
                let isSet = (model.status & bit.mask) != 0
                HStack(spacing: 0.0) {
                    Text(bit.label).bold()
                    Image(systemName: isSet ? "circle.fill" : "circle")
                        .foregroundColor(isSet ? .green : .primary)
                }
            }
        }
    }
}


/// >8370->837F. DATSTK and SUBSTK are editable; STATUS is above.
private struct GPLStatusBlock: View {
    let model: GPLViewModel

    private static let rows: [[(name: String, offset: Int)]] = [
        [("RANDOM", 8), ("TIMER", 9), ("MOTION", 10), ("VDPSTT", 11)],
        [("KEYBRD", 4), ("KEY", 5), ("JOYY", 6), ("JOYX", 7)],
        [("CB", 13), ("YPT", 14), ("XPT", 15)],
    ]

    var body: some View {
        Text("Status Block (>8370):").bold()
        HStack {
            Text("MAXMEM:").bold()
            Text(verbatim: (UInt16(model.statusBlock[0]) << 8 | UInt16(model.statusBlock[1])).hex())
            Spacer().frame(width: 20)
            Text("DATSTK:").bold()
            GPLByteField(model: model, value: \.dataStackPointer)
            Spacer().frame(width: 20)
            Text("SUBSTK:").bold()
            GPLByteField(model: model, value: \.subroutineStackPointer)
            Spacer()
        }
        ForEach(0..<Self.rows.count, id: \.self) { row in
            HStack {
                ForEach(Self.rows[row], id: \.name) { item in
                    Text(verbatim: item.name + ":").bold()
                        .frame(width: 70, alignment: .leading)
                    Text(verbatim: model.statusBlock[item.offset].hex())
                    Spacer().frame(width: 30)
                }
                Spacer()
            }
        }
    }
}


/// Both stacks, top first.
private struct GPLStacks: View {
    let model: GPLViewModel

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading) {
                GPLLabel(text: "Subroutine stack:", help: "Return GROM addresses pushed by CALL, MOVE and SCAN, top first")
                Text(verbatim: model.subroutineStack.isEmpty ? "(empty)" : model.subroutineStack.map { $0.hex() }.joined(separator: " "))
                    .lineLimit(3, reservesSpace: true)   // a fixed height: the window resized as the stacks grew
                    .frame(width: 270, alignment: .leading)
            }
            Spacer().frame(width: 20)
            VStack(alignment: .leading) {
                GPLLabel(text: "Data stack:", help: "Bytes pushed by PUSH, top first")
                Text(verbatim: model.dataStack.isEmpty ? "(empty)" : model.dataStack.map { $0.hex() }.joined(separator: " "))
                    .lineLimit(3, reservesSpace: true)   // a fixed height: the window resized as the stacks grew
                    .frame(width: 270, alignment: .leading)
            }
            Spacer()
        }
    }
}


private struct GPLRegisters: View {
    let model: GPLViewModel

    /// The registers the console ROM's interpreter uses for fixed jobs
    private static let roles: [Int: String] = [
        4: "Dispatch scratch (opcode group)",
        5: "Dispatch scratch (handler address)",
        6: "Value written to the GROM address port",
        8: "Dispatch scratch",
        9: "The GPL opcode (high byte), fetched at >0078",
        11: "BL return address",
        12: "CRU base",
        13: "GROM read data port (>9800 for the console GROMs)",
        14: "System flags (>0100 at reset)",
        15: "VDP write address port (>8C02)",
    ]

    var body: some View {
        ForEach((0...3), id: \.self) { row in
            HStack {
                ForEach((0...3), id: \.self) { col in
                    let reg = row + (col * 4)
                    HStack {
                        GPLLabel(text: String(format: "R%02d:", reg), help: Self.roles[reg])
                        Text(model.registers[reg].hex())
                    }
                    Spacer().frame(width: 36)
                }
                Spacer()
            }
        }
    }
}


/// A bold label with an optional tooltip (underlined when it has one). A view of its own with
/// only constant inputs, so SwiftUI skips it on refresh: a tooltip on a view that re-renders
/// with every refresh never appears, since each update resets AppKit's tooltip tracking.
private struct GPLLabel: View {
    let text: String
    var help: String? = nil

    var body: some View {
        if let help = help {
            Text(verbatim: text).bold()
                .underline()
                .help(help)
        } else {
            Text(verbatim: text).bold()
        }
    }
}


private struct GPLFloatingPoint: View {
    let model: GPLViewModel

    var body: some View {
        GPLFloatRow(model: model, label: "FAC (>834A):", address: GPLViewModel.fac, bytes: model.facBytes)
        GPLFloatRow(model: model, label: "ARG (>835C):", address: GPLViewModel.arg, bytes: model.argBytes)
    }
}


/// FAC or ARG: its 8 bytes, then the radix-100 number they hold, editable while paused.
private struct GPLFloatRow: View {
    let model: GPLViewModel
    let label: String
    let address: UInt16
    let bytes: [UInt8]

    private static let numberWidth: CGFloat = 190

    var body: some View {
        let number = TISectorDecoder.radix100(bytes) ?? "not a number"
        HStack {
            GPLLabel(text: label, help: "The 8 bytes of a radix-100 floating point number, and its value (editable while paused)")
            Text(verbatim: bytes.map { $0.hex() }.joined(separator: " "))
            Spacer().frame(width: 12)
            if (model.isRunning) {
                // Plain text while running: an AppKit field updated 20 times a second costs far more
                // Over a hidden field of the same size, so the rows don't shift on pause/resume
                HiddenTextFieldSizer(width: Self.numberWidth)
                    .overlay(alignment: .leading) {
                        Text(verbatim: number)
                            .padding(.leading, 6)   // line up with the field's text inset
                    }
            } else {
                CommitTextField(text: number) { model.setFloat(at: address, $0) }
                    .frame(width: Self.numberWidth)
            }
            Spacer()
        }
    }
}


#Preview {
    GPLView()
}
