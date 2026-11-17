//
//  TMS9918AView.swift
//  TI994A
//
//  Created by Mike Riccio on 2/11/24.
//

import SwiftUI

struct TMS9918AView: View {
    @Bindable private var model = AppModel.shared.vdpViewModel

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

            // Each row is its own view and reads the model inside its own body, so a
            // change to one value (the VDP address or status register change on nearly
            // every refresh) re-renders only that row instead of the whole window.
            HStack(alignment: .top) {
                VStack(alignment: .leading) {
                    VDPRow {
                        Text("VDP Address:").bold()
                        HexField(value: $model.vdpAddress, isEditable: !model.isCPURunning)
                        Spacer()
                        Text("Mode:").bold()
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

                    VDPRow {
                        Text("Register 0:").bold()
                        HexField(value: $model.reg0, isEditable: !model.isCPURunning)
                        Spacer()
                        BitView(label: "External Video", value: model.reg0, bitMask: 0x01)
                    }

                    VDPRow {
                        Text("Register 1:").bold()
                        HexField(value: $model.reg1, isEditable: !model.isCPURunning)
                        Spacer()
                        BitView(label: " 16K", value: model.reg1, bitMask: 0x80)
                        BitView(label: " Blank Screen", value: model.reg1, bitMask: 0x40)
                        BitView(label: " Int Enable", value: model.reg1, bitMask: 0x20)
                        BitView(label: " Sprite Size", value: model.reg1, bitMask: 0x02)
                        BitView(label: " Sprite Mag", value: model.reg1, bitMask: 0x01)
                    }

                    VDPRow {
                        Text("Register 2:").bold()
                        HexField(value: $model.reg2, isEditable: !model.isCPURunning)
                        Spacer()
                        Text(" Screen Table:").bold()
                        Text(">\(model.screenBaseAddr.hex()) - >\(model.screenLastAddr.hex())")
                    }

                    VDPRow {
                        Text("Register 3:").bold()
                        HexField(value: $model.reg3, isEditable: !model.isCPURunning)
                        Spacer()
                        Text(" Color Table:").bold()
                        Text(">\(model.colorBaseAddr.hex()) - >\(model.colorLastAddr.hex())")
                    }

                    VDPRow {
                        Text("Register 4:").bold()
                        HexField(value: $model.reg4, isEditable: !model.isCPURunning)
                        Spacer()
                        Text(" Character Pattern Table:").bold()
                        Text(">\(model.characterPatternBaseAddr.hex()) - >\(model.characterPatternLastAddr.hex())")
                    }

                    VDPRow {
                        Text("Register 5:").bold()
                        HexField(value: $model.reg5, isEditable: !model.isCPURunning)
                        Spacer()
                        Text(" Sprite Attribute Table:").bold()
                        Text(">\(model.spriteAttributeBaseAddr.hex()) - >\(model.spriteAttributeLastAddr.hex())")
                    }

                    VDPRow {
                        Text("Register 6:").bold()
                        HexField(value: $model.reg6, isEditable: !model.isCPURunning)
                        Spacer()
                        Text(" Sprite Patttern Table:").bold()
                        Text(">\(model.spritePatternBaseAddr.hex()) - >\(model.spritePatternLastAddr.hex())")
                    }

                    VDPRow {
                        Text("Register 7:").bold()
                        HexField(value: $model.reg7, isEditable: !model.isCPURunning)
                        Spacer()
                        Text(" Foreground:").bold()
                        Text("\(colorNames[Int(model.reg7 >> 4)])")
                        Text(" Background:").bold()
                        Text("\(colorNames[Int(model.reg7 & 0x0f)])")
                    }

                    VDPRow {
                        Text("Status Reg:").bold()
                        HexField(value: $model.statusReg, isEditable: !model.isCPURunning)
                        Spacer()
                        BitView(label: " Interrupt", value: model.statusReg, bitMask: 0x80)
                        BitView(label: " Coincidence", value: model.statusReg, bitMask: 0x20)
                        BitView(label: " 5th Sprite", value: model.statusReg, bitMask: 0x40)
                        Text("\(model.fifthSpriteNumber)")
                            .disabled((model.statusReg & 0x40) == 0)
                    }

                    Spacer().frame(height: 20)

                    HStack {
                        MemoryPoolView(model: AppModel.shared.vdpMemoryViewModel, id: .vdpExplorer)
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


/// One row of the VDP Explorer. The content closure runs inside this view's body, so
/// Observation tracks the model properties it reads against this row alone.
private struct VDPRow<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        HStack {
            content()
        }
    }
}


/// A single register bit indicator. Takes the register by value so it re-renders
/// only when that register changes.
struct BitView: View {
    let label: String
    let value: UInt8
    let bitMask: UInt8

    private var isSet: Bool { (value & bitMask) != 0 }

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
    TMS9918AView()
}
