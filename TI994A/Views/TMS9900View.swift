//
//  TMS9900View.swift
//  TI994A
//
//  Created by Mike Riccio on 1/22/24.
//

import SwiftUI

struct TMS9900View: View {
    @Bindable private var model = AppModel.shared.cpuViewModel
    @State private var showingResetAlert = false
    @State private var showingLoadInterruptAlert = false

    var body: some View {
        ZStack {
            HostingWindowFinder { window in
                if let window = window {
                    AppModel.shared.registerWindow(.cpuExplorer, window.windowNumber)
                }
            }

            HStack(alignment: .top) {
                VStack(alignment: .leading) {
                    HStack {
                        Text("ST:").bold()
                        TextField("", value: $model.st, formatter: HexWordFormatter())
                            .hexWordSize()
                        Spacer().frame(width: 10)
                        TMS9900StatusView(st: model.st)
                    }

                    Spacer().frame(height: 20)

                    HStack {
                        Text("PC:").bold()
                        TextField("", value: $model.instrPC, formatter: HexWordFormatter())
                            .hexWordSize()
                        if (model.isRunning) {
                            Button("Pause", systemImage: "pause.fill") {
                                model.pause()
                            }
                            .labelStyle(.iconOnly)
                        }
                        else {
                            Button("Play", systemImage: "play.fill") {
                                model.resume()
                            }
                            .labelStyle(.iconOnly)
                        }
                        Button("Step", systemImage: "forward.end.fill") {
                            model.step();
                        }
                        .disabled(model.isRunning)
                        .labelStyle(.iconOnly)

                        Spacer()

                        HStack(spacing: 0.0) {
                            Text("Idle").bold()
                            Image(systemName: model.isIdling ? "circle.fill": "circle")
                                .foregroundColor(model.isIdling ? .green : .black)
                        }

                        Button("Reset") {
                            showingResetAlert = true
                        }
                        .alert(isPresented:$showingResetAlert) {
                            Alert(
                                title: Text("Are you sure you want to reset the CPU?"),
                                message: Text("This action cannot be undone"),
                                primaryButton: .destructive(Text("Yes")) {
                                    model.reset()
                                },
                                secondaryButton: .cancel(Text("No"))
                            )
                        }

                        Button("Load Int") {
                            showingLoadInterruptAlert = true
                        }
                        .alert(isPresented:$showingLoadInterruptAlert) {
                            Alert(
                                title: Text("Are you sure you want to issue a Load Interrupt?"),
                                message: Text("This action cannot be undone"),
                                primaryButton: .destructive(Text("Yes")) {
                                    model.loadInterrupt()
                                },
                                secondaryButton: .cancel(Text("No"))
                            )
                        }
                    }

                    HStack {
                        if let previousInstruction = model.previousInstruction {
                            Text(verbatim: previousInstruction.address).bold()
                            Text(verbatim: previousInstruction.words)
                            Text(verbatim: previousInstruction.description)
                        }
                        else {
                            Text(" ")
                        }
                        Spacer()
                    }
                    .foregroundColor(.gray)

                    HStack {
                        Text(model.instrPC.hex()).bold()
                        if let currentInstruction = model.currentInstruction {
                            Text(verbatim: currentInstruction.words).foregroundColor(.gray)
                            Text(verbatim: currentInstruction.description)
                        }
                        Spacer()
                        Toggle(isOn: $model.debugInstructions) {
                            Text("Debug Output")
                        }
                        .toggleStyle(.checkbox)
                    }

                    Spacer().frame(height: 20)

                    HStack {
                        Text("WP:").bold()
                        TextField("", value: $model.wp, formatter: HexWordFormatter())
                            .hexWordSize()
                        Spacer()
                    }

                    ForEach((0...3), id: \.self) { row in
                        HStack {
                            ForEach((0...3), id: \.self) { col in
                                let reg = row + (col * 4)
                                Text(String(format: "R%02d:", reg)).bold()
                                Text(model.registers[reg].hex())
                                Spacer().frame(width: 36)
                            }
                            Spacer()
                        }
                    }

                    Spacer().frame(height: 20)

                    HStack {
                        Text("VDP Address:").bold()
                        TextField("", value: $model.vdpAddress, formatter: HexWordFormatter())
                            .hexWordSize()
                        Spacer()
                    }

                    Spacer().frame(height: 20)

                    HStack {
                        Text("GROM Address:").bold()
                        TextField("", value: $model.gromAddress, formatter: HexWordFormatter())
                            .hexWordSize()
                        Spacer()
                    }
                }

                Spacer()
            }
            .padding(20.0)
            .font(.body.monospaced())
        }
        .padding(20.0)
    }
}


/// Status word indicators. Takes the raw status bits by value so it only re-renders
/// when the status word itself changes.
struct TMS9900StatusView: View {
    let st: UInt16

    var body: some View {
        HStack {
            TMS9900StatusBitView(st: st, label: "L>", bit: .L)
            TMS9900StatusBitView(st: st, label: "A>", bit: .A)
            TMS9900StatusBitView(st: st, label: "=", bit: .EQ)
            TMS9900StatusBitView(st: st, label: "C", bit: .C)
            TMS9900StatusBitView(st: st, label: "O", bit: .OV)
            TMS9900StatusBitView(st: st, label: "P", bit: .OP)
            TMS9900StatusBitView(st: st, label: "X", bit: .X)
            Text("IntMask:")
                .bold()
            Text("\(String(describing: (st & TMS9900StatusBit.INT.rawValue)))")
        }
    }
}


struct TMS9900StatusBitView: View {
    let st: UInt16
    let label: String
    let bit: TMS9900StatusBit

    private var isSet: Bool { (st & bit.rawValue) != 0 }

    var body: some View {
        HStack(spacing: 0.0) {
            Text(label)
                .bold()
            Image(systemName: isSet ? "circle.fill" : "circle")
                .foregroundColor(isSet ? .green : .black)
        }
    }
}


#Preview {
    TMS9900View()
}
