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

                    VDPRow {
                        Text("Chip:").bold()
                        Text(model.isUnlocked ? "\(model.chipName) (unlocked)" : model.chipName)
                        Spacer()
                    }
                    .frame(height: 20)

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
                        HexField(value: .constant(model.statusReg), isEditable: false)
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

                if (model.hasF18A) {
                    Divider()
                    F18APanel(model: model)
                        .frame(width: F18APanel.width, alignment: .leading)
                }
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
                .foregroundColor(isSet ? .green : .primary)
        }
    }
}


private extension String {
    func ifEmpty(_ replacement: String) -> String { isEmpty ? replacement : self }
}


/// The F18A personality's internals, shown while an F18A-class chip is unlocked: the GPU,
/// VR0–VR63 (editable while paused), what the enhanced registers select, the status
/// registers and the palette. Each part reads only the model values it shows.
private struct F18APanel: View {
    static let width: CGFloat = 470

    let model: TMS9918AViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            F18AVersionRow(model: model)
            Spacer().frame(height: 6)
            F18AGPUView(model: model)
            Spacer().frame(height: 6)
            F18ARegisterGrid(model: model)
            Spacer().frame(height: 6)
            F18ADecodedRegisters(model: model)
            Spacer().frame(height: 6)
            F18AStatusView(model: model)
            Spacer().frame(height: 6)
            F18APaletteView(model: model)
        }
    }
}


private struct F18AVersionRow: View {
    let model: TMS9918AViewModel

    var body: some View {
        HStack {
            Text("F18A").bold()
            // SR14: the feature level as major and minor nibbles
            Text(verbatim: String(format: "Version %X.%X", model.f18aStatus[14] >> 4, model.f18aStatus[14] & 0x0f))
            Spacer()
        }
    }
}


private struct F18AGPUView: View {
    let model: TMS9918AViewModel

    var body: some View {
        let gpu = model.gpu
        let st = UInt8(gpu.status >> 8)
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text("GPU:").bold()
                Text(gpu.isRunning ? "Running" : "Idle")
                Spacer()
                Text("PC").bold()
                Text(verbatim: ">" + gpu.pc.hex())
                Text("WP").bold()
                Text(verbatim: ">" + gpu.wp.hex())
                Text("ST").bold()
                Text(verbatim: ">" + gpu.status.hex())
            }
            HStack(spacing: 6) {
                BitView(label: "L>", value: st, bitMask: 0x80)
                BitView(label: "A>", value: st, bitMask: 0x40)
                BitView(label: "=", value: st, bitMask: 0x20)
                BitView(label: "C", value: st, bitMask: 0x10)
                BitView(label: "O", value: st, bitMask: 0x08)
                BitView(label: "P", value: st, bitMask: 0x04)
            }
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 3) {
                ForEach(0..<4, id: \.self) { row in
                    GridRow {
                        ForEach(0..<4, id: \.self) { column in
                            let register = row * 4 + column
                            HStack(spacing: 4) {
                                Text(verbatim: "R\(register)").bold()
                                    .frame(width: 30, alignment: .leading)
                                Text(verbatim: ">" + gpu.registers[register].hex())
                            }
                        }
                    }
                }
            }
        }
    }
}


private struct F18ARegisterGrid: View {
    @Bindable var model: TMS9918AViewModel

    var body: some View {
        let isEditable = !model.isCPURunning
        VStack(alignment: .leading, spacing: 3) {
            ForEach(0..<8, id: \.self) { row in
                HStack(spacing: 6) {
                    Text(verbatim: String(format: "VR%02d:", row * 8)).bold()
                    ForEach(0..<8, id: \.self) { column in
                        let register = row * 8 + column
                        HexField(value: Binding(get: { model.f18aRegisters[register] },
                                                set: { model.setF18ARegister(register, $0) }),
                                 isEditable: isEditable)
                        .help("VR\(register)")
                    }
                }
            }
        }
    }
}


/// What the enhanced registers select, decoded.
private struct F18ADecodedRegisters: View {
    let model: TMS9918AViewModel

    var body: some View {
        let r = model.f18aRegisters
        let tileECM = Int((r[49] & 0x30) >> 4)
        let spriteECM = Int(r[49] & 0x03)
        let increment = Int(Int8(bitPattern: r[48]))
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text("Tile Layer 2:").bold()
                Text((r[49] & 0x80) != 0 ? "On " : "Off")
                Text("Names").bold()
                Text(verbatim: ">" + (UInt16(r[10] & 0x0f) << 10).hex())
                Text("Colors").bold()
                Text(verbatim: ">" + (UInt16(r[11]) << 6).hex())
            }
            HStack {
                Text("Layers:").bold()
                Text((r[50] & 0x01) != 0 ? "T2 over T1" : "T1 over T2")
                Text((r[50] & 0x10) != 0 ? "· T1 off" : "")
                Text((r[50] & 0x02) != 0 ? "· attributes per position" : "")
            }
            HStack {
                Text("Scroll:").bold()
                Text(verbatim: "T1 \(r[27]),\(r[28])  T2 \(r[25]),\(r[26])")
                Text("Rows:").bold()
                Text((r[49] & 0x40) != 0 ? "30" : "24")
            }
            HStack {
                Text("ECM:").bold()
                Text(verbatim: "tiles \(tileECM), sprites \(spriteECM)")
                Text("Palettes:").bold()
                Text(verbatim: "T1 \(r[24] & 0x03) T2 \((r[24] & 0x0c) >> 2) S \((r[24] & 0x30) >> 4)")
            }
            HStack {
                Text("Line Interrupt:").bold()
                Text(verbatim: "\(r[19])")
                Text("VRAM Increment:").bold()
                Text(verbatim: "\(increment)")
            }
            HStack {
                Text("Sprites:").bold()
                Text(verbatim: "\(r[30]) a line, \(r[51]) a frame")
                Text((r[49] & 0x08) != 0 ? "· real Y" : "")
            }
            HStack {
                Text("Bitmap:").bold()
                Text((r[31] & 0x80) != 0 ? "On " : "Off")
                Text(verbatim: ">" + (UInt16(r[32]) << 6).hex())
                Text(verbatim: "at \(r[33]),\(r[34]) size \(r[35])×\(r[36])")
            }
            HStack {
                Text("GPU Triggers:").bold()
                Text(verbatim: [(r[50] & 0x40) != 0 ? "every line" : nil,
                                (r[50] & 0x20) != 0 ? "every frame" : nil].compactMap { $0 }.joined(separator: ", ").ifEmpty("none"))
                Spacer()
            }
        }
    }
}


private struct F18AStatusView: View {
    let model: TMS9918AViewModel

    var body: some View {
        let s = model.f18aStatus
        VStack(alignment: .leading, spacing: 3) {
            ForEach(0..<2, id: \.self) { row in
                HStack(spacing: 6) {
                    Text(verbatim: String(format: "SR%02d:", row * 8)).bold()
                    ForEach(0..<8, id: \.self) { column in
                        Text(verbatim: s[row * 8 + column].hex())
                            .help("SR\(row * 8 + column)")
                    }
                }
            }
            HStack(spacing: 6) {
                Text("Raster Line:").bold()
                Text(verbatim: "\(s[3])".leftPad(toLength: 3))
                BitView(label: " Line Int", value: s[1], bitMask: 0x01)
                BitView(label: " Blanking", value: s[1], bitMask: 0x02)
            }
        }
    }
}


private struct F18APaletteView: View {
    let model: TMS9918AViewModel

    var body: some View {
        let palette = model.f18aPalette
        VStack(alignment: .leading, spacing: 2) {
            Text("Palette:").bold()
            ForEach(0..<4, id: \.self) { row in
                HStack(spacing: 2) {
                    Text(verbatim: "\(row)").bold()
                        .frame(width: 14, alignment: .leading)
                    ForEach(0..<16, id: \.self) { column in
                        let index = row * 16 + column
                        let value = palette[index]
                        Rectangle()
                            .fill(Color(red: Double((value >> 8) & 0x0f) / 15,
                                        green: Double((value >> 4) & 0x0f) / 15,
                                        blue: Double(value & 0x0f) / 15))
                            .frame(width: 18, height: 14)
                            .overlay(Rectangle().stroke(Color.secondary.opacity(0.5), lineWidth: 0.5))
                            .help(String(format: "Entry %d: >%03X", index, value))
                    }
                }
            }
        }
    }
}


#Preview {
    TMS9918AView()
}
