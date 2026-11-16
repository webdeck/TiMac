//
//  TMS9918AView.swift
//  TI994A
//
//  Created by Mike Riccio on 2/11/24.
//

import SwiftUI
import Observation // Import Observation framework

struct TMS9918AView: View {
    // Changed @ObservedObject to @State for @Observable ViewModel
    @State private var model = TMS9918AViewModel(windowId: .vdpExplorer)
    
    // The MemoryPoolView internally initializes its own MemoryPoolViewModel
    // which is now @Observable. So no change needed here directly.
    private let memoryPoolView = MemoryPoolView(pool: TMS9918AVDP.shared.memory, id: .vdpExplorer, wordOriented: false)

    private let modeNames = [
        "Graphics 1",
        "Graphics 2",
        "Multicolor",
        "Bitmap Text",
        "Text",
        "Bitmap Multicolor",
        "Invalid (6)",
        "Invalid (7)"
    ]
    
    private let colorNames = [
        "Transparent (0)",
        "Black (1)",
        "Medium Green (2)",
        "Light Green (3)",
        "Dark Blue (4)",
        "Light Blue (5)",
        "Dark Red (6)",
        "Cyan (7)",
        "Medium Red (8)",
        "Light Red (9)",
        "Dark Yellow (A)",
        "Light Yellow (B)",
        "Dark Green (C)",
        "Magenta (D)",
        "Gray (E)",
        "White (F)"
    ]
    
    
    var body: some View {
        ZStack {
            HostingWindowFinder { window in
                if let window = window {
                    AppModel.shared.registerWindow(.vdpExplorer, window.windowNumber)
                }
            }

            HStack(alignment: .top) {
                VStack(alignment: .leading) {
                    HStack {
                        Text("VDP Address:").bold()
                        TextField("", value: $model.vdpAddress, formatter: HexWordFormatter())
                            .hexWordSize()
                        Spacer()
                        Text("Mode:").bold()
                        // Since model.mode is a simple enum and not directly @Published,
                        // reading it directly will cause the view to observe `model` as a whole.
                        Text("\(modeNames[model.mode.rawValue])")
                        Spacer()
                        Text("Active Sprites:").bold()
                            .disabled(!model.mode.hasSprites())
                        Text("\(model.numActiveSprites)")
                            .disabled(!model.mode.hasSprites())
                        Spacer()
                        Toggle(isOn: $model.debug) {
                            Text("Debug Output")
                        }
                        .toggleStyle(.checkbox)
                    }
                    
                    Spacer().frame(height:20)
                    
                    HStack {
                        Text("Register 0:").bold()
                        TextField("", value: $model.reg0, formatter: HexByteFormatter())
                            .hexByteSize()
                        Spacer()
                        BitView(label: "External Video", reg: $model.reg0, bitMask: 0x01)
                    }
                    
                    HStack {
                        Text("Register 1:").bold()
                        TextField("", value: $model.reg1, formatter: HexByteFormatter())
                            .hexByteSize()
                        Spacer()
                        BitView(label: " 16K", reg: $model.reg1, bitMask: 0x80)
                        BitView(label: " Blank Screen", reg: $model.reg1, bitMask: 0x40)
                        BitView(label: " Int Enable", reg: $model.reg1, bitMask: 0x20)
                        BitView(label: " Sprite Size", reg: $model.reg1, bitMask: 0x02)
                        BitView(label: " Sprite Mag", reg: $model.reg1, bitMask: 0x01)
                    }
                    
                    HStack {
                        Text("Register 2:").bold()
                        TextField("", value: $model.reg2, formatter: HexByteFormatter())
                            .hexByteSize()
                        Spacer()
                        Text(" Screen Table:").bold()
                        Text(">\(model.screenBaseAddr.hex()) - >\(model.screenLastAddr.hex())")
                    }
                    
                    HStack {
                        Text("Register 3:").bold()
                        TextField("", value: $model.reg3, formatter: HexByteFormatter())
                            .hexByteSize()
                        Spacer()
                        Text(" Color Table:").bold()
                        Text(">\(model.colorBaseAddr.hex()) - >\(model.colorLastAddr.hex())")
                    }
                    
                    HStack {
                        Text("Register 4:").bold()
                        TextField("", value: $model.reg4, formatter: HexByteFormatter())
                            .hexByteSize()
                        Spacer()
                        Text(" Character Pattern Table:").bold()
                        Text(">\(model.characterPatternBaseAddr.hex()) - >\(model.characterPatternLastAddr.hex())")
                    }
                    
                    HStack {
                        Text("Register 5:").bold()
                        TextField("", value: $model.reg5, formatter: HexByteFormatter())
                            .hexByteSize()
                        Spacer()
                        Text(" Sprite Attribute Table:").bold()
                        Text(">\(model.spriteAttributeBaseAddr.hex()) - >\(model.spriteAttributeLastAddr.hex())")
                    }
                    
                    HStack {
                        Text("Register 6:").bold()
                        TextField("", value: $model.reg6, formatter: HexByteFormatter())
                            .hexByteSize()
                        Spacer()
                        Text(" Sprite Patttern Table:").bold()
                        Text(">\(model.spritePatternBaseAddr.hex()) - >\(model.spritePatternLastAddr.hex())")
                    }
                    
                    HStack {
                        Text("Register 7:").bold()
                        TextField("", value: $model.reg7, formatter: HexByteFormatter())
                            .hexByteSize()
                        Spacer()
                        Text(" Foreground:").bold()
                        Text("\(colorNames[Int(model.reg7 >> 4)])")
                        Text(" Background:").bold()
                        Text("\(colorNames[Int(model.reg7 & 0x0f)])")
                    }
                    
                    HStack {
                        Text("Status Reg:").bold()
                        TextField("", value: $model.statusReg, formatter: HexByteFormatter())
                            .hexByteSize()
                        Spacer()
                        BitView(label: " Interrupt", reg: $model.statusReg, bitMask: 0x80)
                        BitView(label: " Coincidence", reg: $model.statusReg, bitMask: 0x20)
                        BitView(label: " 5th Sprite", reg: $model.statusReg, bitMask: 0x40)
                        Text("\(model.fifthSpriteNumber)")
                            .disabled((model.statusReg & 0x40) == 0)
                    }
                    
                    Spacer().frame(height: 20)
                    
                    HStack {
                        memoryPoolView
                        Spacer()
                    }
                }
                
                Spacer()
            }
            .padding(20.0)
        .font(.body.monospaced())
        }
    }
}


struct BitView: View {
    var label: String
    @Binding var reg: UInt8 // @Binding works directly with @Observable properties
    var bitMask: UInt8
    
    var body: some View {
        HStack(spacing: 0.0) {
            Text(label)
                .bold()
            Image(systemName: getImageName())
                .foregroundColor(getImageColor())
        }
    }
    
    private func getImageName() -> String {
        if ((reg & bitMask) != 0) {
            return "circle.fill"
        } else {
            return "circle"
        }
    }
    
    private func getImageColor() -> Color {
        if ((reg & bitMask) != 0) {
            return .green
        } else {
            return .black
        }
    }
}


#Preview {
    TMS9918AView()
}
