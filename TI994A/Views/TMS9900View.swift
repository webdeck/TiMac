//
//  TMS9900View.swift
//  TI994A
//
//  Created by Mike Riccio on 1/22/24.
//

import SwiftUI

struct TMS9900View: View {
    @ObservedObject private var cpu: TMS9900CPU
    @State private var pcString: String
    @State private var wpString: String
    @State private var stString: String
    @State private var gromAddressString: String
    @State private var vdpAddressString: String
    @State private var showingResetAlert = false
    @State private var showingLoadInterruptAlert = false

    public init(_ cpu: TMS9900CPU) {
        self.cpu = cpu
        pcString = cpu.instrPC.hex()
        wpString = cpu.wp.hex()
        stString = cpu.st.value.hex()
        gromAddressString = cpu.memory.gromAddress.hex()
        vdpAddressString = cpu.memory.vdpAddress.hex()
    }

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading) {
                HStack {
                    Text("ST:").bold()
                    TextField("", text: $stString)
                        .hexWordSize()
                        .onSubmit {
                            setST(stString)
                        }
                        .onChange(of: cpu.st.value) {
                            self.stString = cpu.st.value.hex()
                        }
                    Spacer().frame(width: 10)
                    TMS9900StatusView(cpu)
                }

                Spacer().frame(height: 20)

                HStack {
                    Text("PC:").bold()
                    TextField("", text: $pcString)
                        .hexWordSize()
                        .onSubmit {
                            setPC(pcString)
                        }
                        .onChange(of: cpu.instrPC) {
                            self.pcString = cpu.instrPC.hex()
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
                    
                    Spacer().frame(width: 135)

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
                        Text(currentInstruction.wordsAsString).foregroundColor(.gray)
                        Text(currentInstruction.description)
                    }
                    Spacer()
                }
                
                Spacer().frame(height: 20)

                HStack {
                    Text("WP:").bold()
                    TextField("", text: $wpString)
                        .hexWordSize()
                        .onSubmit {
                            setWP(wpString)
                        }
                        .onChange(of: cpu.wp) {
                            self.wpString = cpu.wp.hex()
                        }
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
                    TextField("", text: $vdpAddressString)
                        .hexWordSize()
                        .onSubmit {
                            setGromAddress(vdpAddressString)
                        }
                        .onChange(of: cpu.memory.vdpAddress) {
                            self.gromAddressString = cpu.memory.vdpAddress.hex()
                        }
                    Spacer()
                }

                Spacer().frame(height: 20)

                HStack {
                    Text("GROM Address:").bold()
                    TextField("", text: $gromAddressString)
                        .hexWordSize()
                        .onSubmit {
                            setGromAddress(gromAddressString)
                        }
                        .onChange(of: cpu.memory.gromAddress) {
                            self.gromAddressString = cpu.memory.gromAddress.hex()
                        }
                    Spacer()
                }
            }

            Spacer()
        }
        .font(.body.monospaced())
    }
    
    func setPC(_ pcString: String) {
        cpu.setPC(UInt16(pcString, radix: 16) ?? 0)
        cpu.decodeInstruction()
        if let currentInstruction = cpu.currentInstruction {
            self.pcString = currentInstruction.address.hex()
        }
    }
    
    func setWP(_ wpString: String) {
        cpu.setWP(UInt16(wpString, radix: 16) ?? 0)
        self.wpString = cpu.wp.hex()
    }
    
    func setST(_ stString: String) {
        cpu.setST(UInt16(stString, radix: 16) ?? 0)
        self.stString = cpu.st.value.hex()
    }
    
    func setGromAddress(_ gromAddressString: String) {
        cpu.memory.gromAddress = UInt16(gromAddressString, radix: 16) ?? 0
        self.gromAddressString = cpu.memory.gromAddress.hex()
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
