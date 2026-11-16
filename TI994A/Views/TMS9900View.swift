//
//  TMS9900View.swift
//  TI994A
//
//  Created by Mike Riccio on 1/22/24.
//

import SwiftUI
import Observation // Import Observation framework

struct TMS9900View: View {
    // Changed @ObservedObject to @State for @Observable ViewModel
    @State private var model = TMS9900ViewModel.shared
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
                        // Pass the model directly, SwiftUI will handle observation with @State
                        // or @Bindable for child views
                        TMS9900StatusView(model)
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
                            Text(previousInstruction.address.hex()).bold()
                            Text(previousInstruction.wordsAsString.padding(toLength: 14, withPad: " ", startingAt: 0))
                            Text(previousInstruction.description)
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
                            Text(currentInstruction.wordsAsString.padding(toLength: 14, withPad: " ", startingAt: 0)).foregroundColor(.gray)
                            Text(currentInstruction.description)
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
                                let reg = UInt(row + (col * 4))
                                Text(String(format: "R%02d:", reg)).bold()
                                Text(model.readRegister(reg).hex())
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


struct TMS9900StatusView: View {
    // Changed @ObservedObject to @Bindable for @Observable ViewModel in child view
    // Using @Bindable allows two-way binding with properties of an observable object
    @Bindable private var model: TMS9900ViewModel
    
    public init(_ model: TMS9900ViewModel) {
        self.model = model
    }
    
    var body: some View {
        HStack {
            // Pass the model directly, will be picked up by @Bindable in sub-child view
            TMS9900StatusBitView(model, label: "L>", bit: .L)
            TMS9900StatusBitView(model, label: "A>", bit: .A)
            TMS9900StatusBitView(model, label: "=", bit: .EQ)
            TMS9900StatusBitView(model, label: "C", bit: .C)
            TMS9900StatusBitView(model, label: "O", bit: .OV)
            TMS9900StatusBitView(model, label: "P", bit: .OP)
            TMS9900StatusBitView(model, label: "X", bit: .X)
            Text("IntMask:")
                .bold()
            Text("\(String(describing: (model.st & TMS9900StatusBit.INT.rawValue)))")
        }
    }
}


struct TMS9900StatusBitView: View {
    // Changed @ObservedObject to @Bindable for @Observable ViewModel in child view
    @Bindable private var model: TMS9900ViewModel
    private var label: String
    private var bit: TMS9900StatusBit
    
    public init(_ model: TMS9900ViewModel, label: String, bit: TMS9900StatusBit) {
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
        if ((model.st & bit.rawValue) != 0) {
            return "circle.fill"
        } else {
            return "circle"
        }
    }
    
    private func getImageColor() -> Color {
        if ((model.st & bit.rawValue) != 0) {
            return .green
        } else {
            return .black
        }
    }
}


#Preview {
    TMS9900View()
}
