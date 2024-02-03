//
//  TMS9900View.swift
//  TI994A
//
//  Created by Mike Riccio on 1/22/24.
//

import SwiftUI

struct TMS9900View: View {
    @ObservedObject private var cpu: TMS9900CPU
    @State private var showingResetAlert = false
    @State private var showingLoadInterruptAlert = false

    public init(_ cpu: TMS9900CPU) {
        self.cpu = cpu
    }

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading) {
                HStack {
                    Text("ST:").bold()
                    TextField("", value: $cpu.st.value, formatter: HexWordFormatter())
                        .hexWordSize()
                    Spacer().frame(width: 10)
                    TMS9900StatusView(cpu)
                }

                Spacer().frame(height: 20)

                HStack {
                    Text("PC:").bold()
                    TextField("", value: $cpu.instrPC, formatter: HexWordFormatter())
                        .hexWordSize()
                        .onChange(of: cpu.instrPC) {
                            if (!cpu.isRunning) {
                                cpu.setPC(cpu.instrPC)
                                cpu.decodeInstruction()
                            }
                        }
                    if (cpu.isRunning) {
                        Button("Pause", systemImage: "pause.fill") {
                            cpu.pause()
                        }
                        .labelStyle(.iconOnly)
                    }
                    else {
                        Button("Play", systemImage: "play.fill") {
                            cpu.resume()
                        }
                        .labelStyle(.iconOnly)
                    }
                    Button("Step", systemImage: "forward.end.fill") {
                        cpu.step();
                    }
                    .disabled(cpu.isRunning)
                    .labelStyle(.iconOnly)
                    
                    Spacer()

                    Button("Reset") {
                        showingResetAlert = true
                    }
                    .alert(isPresented:$showingResetAlert) {
                        Alert(
                            title: Text("Are you sure you want to reset the CPU?"),
                            message: Text("This action cannot be undone"),
                            primaryButton: .destructive(Text("Yes")) {
                                cpu.reset()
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
                                cpu.loadInterrupt()
                            },
                            secondaryButton: .cancel(Text("No"))
                        )
                    }
                }
                            
                HStack {
                    Text(cpu.instrPC.hex()).bold()
                    if let currentInstruction = cpu.currentInstruction {
                        Text(currentInstruction.wordsAsString.padding(toLength: 14, withPad: " ", startingAt: 0)).foregroundColor(.gray)
                        Text(currentInstruction.description)
                    }
                    Spacer()
                    Toggle(isOn: $cpu.debugInstructions) {
                        Text("Debug Output")
                    }
                    .toggleStyle(.checkbox)
                }
                
                Spacer().frame(height: 20)

                HStack {
                    Text("WP:").bold()
                    TextField("", value: $cpu.wp, formatter: HexWordFormatter())
                        .hexWordSize()
                    Spacer()
                }
                            
                ForEach((0...3), id: \.self) { row in
                    HStack {
                        ForEach((0...3), id: \.self) { col in
                            let reg = UInt(row + (col * 4))
                            Text(String(format: "R%02d:", reg)).bold()
                            Text(cpu.readRegister(reg).hex())
                            Spacer().frame(width: 36)
                        }
                        Spacer()
                    }
                }
                
                Spacer().frame(height: 20)

                HStack {
                    Text("VDP Address:").bold()
                    TextField("", value: $cpu.memory.vdpAddress, formatter: HexWordFormatter())
                        .hexWordSize()
                    Spacer()
                }

                Spacer().frame(height: 20)

                HStack {
                    Text("GROM Address:").bold()
                    TextField("", value: $cpu.memory.gromAddress, formatter: HexWordFormatter())
                        .hexWordSize()
                    Spacer()
                }
            }

            Spacer()
        }
        .padding(20.0)
        .font(.body.monospaced())
    }
}


struct TMS9900StatusView: View {
    @ObservedObject private var cpu: TMS9900CPU
    
    public init(_ cpu: TMS9900CPU) {
        self.cpu = cpu
    }
    
    var body: some View {
        HStack {
            TMS9900StatusBitView(cpu, label: "L>", bit: .L)
            TMS9900StatusBitView(cpu, label: "A>", bit: .A)
            TMS9900StatusBitView(cpu, label: "=", bit: .EQ)
            TMS9900StatusBitView(cpu, label: "C", bit: .C)
            TMS9900StatusBitView(cpu, label: "O", bit: .OV)
            TMS9900StatusBitView(cpu, label: "P", bit: .OP)
            TMS9900StatusBitView(cpu, label: "X", bit: .X)
            Text("IntMask:")
                .bold()
            Text("\(String(describing: (cpu.st.value & TMS9900StatusBit.INT.rawValue)))")
        }
    }
}


struct TMS9900StatusBitView: View {
    @ObservedObject private var cpu: TMS9900CPU
    private var label: String
    private var bit: TMS9900StatusBit
    
    public init(_ cpu: TMS9900CPU, label: String, bit: TMS9900StatusBit) {
        self.cpu = cpu
        self.label = label
        self.bit = bit
    }
    
    var body: some View {
        HStack(spacing: 0.0) {
            Text(label)
                .bold()
            Image(systemName: getImageName())
                .foregroundColor(getImageColor())

        }
    }
    
    private func getImageName() -> String {
        if (cpu.st.testBit(bit)) {
            return "circle.fill"
        } else {
            return "circle"
        }
    }
    
    private func getImageColor() -> Color {
        if (cpu.st.testBit(bit)) {
            return .green
        } else {
            return .black
        }
    }
}


#Preview {
    TMS9900View(TMS9900CPU.shared)
}
