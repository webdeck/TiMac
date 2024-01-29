//
//  TMS9900View.swift
//  TI994A
//
//  Created by Mike Riccio on 1/22/24.
//

import SwiftUI

struct TMS9900View: View {
    @ObservedObject private var model: TMS9900CPU
    @State private var pcString: String
    @State private var wpString: String
    @State private var stString: String
    @State private var showingResetAlert = false
    @State private var showingLoadInterruptAlert = false

    public init(_ model: TMS9900CPU) {
        self.model = model
        pcString = model.instrPC.hex()
        wpString = model.wp.hex()
        stString = model.st.value.hex()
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
                        .onChange(of: model.st.value) {
                            self.stString = model.st.value.hex()
                        }
                    Spacer().frame(width: 10)
                    TMS9900StatusView(model)
                }

                Spacer().frame(height: 20)

                HStack {
                    Text("PC:").bold()
                    TextField("", text: $pcString)
                        .hexWordSize()
                        .onSubmit {
                            setPC(pcString)
                        }
                        .onChange(of: model.instrPC) {
                            self.pcString = model.instrPC.hex()
                        }

                    Button("Step", systemImage: "forward.end.fill") {
                        model.step();
                    }
                    Spacer().frame(width: 135)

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
                    Text(model.instrPC.hex()).bold()
                    if let currentInstruction = model.currentInstruction {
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
                        .onChange(of: model.wp) {
                            self.wpString = model.wp.hex()
                        }
                    Spacer()
                }
                            
                ForEach((0...3), id: \.self) { row in
                    HStack {
                        ForEach((0...3), id: \.self) { col in
                            let reg = UInt(row + (col * 4))
                            Text(String(format: "R%02d:", reg)).bold()
                            Text(model.readRegister(reg).hex())
                            Spacer().frame(width: 36)
                        }
                        Spacer()
                    }
                }
            }

            Spacer()
        }
        .font(.body.monospaced())
    }
    
    func setPC(_ pcString: String) {
        model.setPC(UInt16(pcString, radix: 16) ?? 0)
        model.decodeInstruction()
        if let currentInstruction = model.currentInstruction {
            self.pcString = currentInstruction.address.hex()
        }
    }
    
    func setWP(_ wpString: String) {
        model.setWP(UInt16(wpString, radix: 16) ?? 0)
        self.wpString = model.wp.hex()
    }
    
    func setST(_ stString: String) {
        model.setST(UInt16(stString, radix: 16) ?? 0)
        self.stString = model.st.value.hex()
    }
}


struct TMS9900StatusView: View {
    @ObservedObject private var model: TMS9900CPU
    
    public init(_ model: TMS9900CPU) {
        self.model = model
    }
    
    var body: some View {
        HStack {
            TMS9900StatusBitView(model, label: "L>", bit: TMS9900Status.L)
            TMS9900StatusBitView(model, label: "A>", bit: TMS9900Status.A)
            TMS9900StatusBitView(model, label: "=", bit: TMS9900Status.EQ)
            TMS9900StatusBitView(model, label: "C", bit: TMS9900Status.C)
            TMS9900StatusBitView(model, label: "O", bit: TMS9900Status.OV)
            TMS9900StatusBitView(model, label: "P", bit: TMS9900Status.OP)
            TMS9900StatusBitView(model, label: "X", bit: TMS9900Status.X)
            Text("IntMask:")
                .bold()
            Text("\(String(describing: (model.st.value & TMS9900Status.INT)))")
        }
    }
}


struct TMS9900StatusBitView: View {
    @ObservedObject private var model: TMS9900CPU
    private var label: String
    private var bit: UInt16
    
    public init(_ model: TMS9900CPU, label: String, bit: UInt16) {
        self.model = model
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
        if ((model.st.value & bit) != 0) {
            return "circle.fill"
        } else {
            return "circle"
        }
    }
    
    private func getImageColor() -> Color {
        if ((model.st.value & bit) != 0) {
            return .green
        } else {
            return .black
        }
    }
}


#Preview {
    TMS9900View(TMS9900CPU.shared)
}
