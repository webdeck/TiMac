//
//  VDPView.swift
//  TiMac
//
//  Created by Mike Riccio on 2/11/24.
//

import SwiftUI

struct VDPView: View {
    @Bindable private var model = AppModel.shared.vdpViewModel

    var body: some View {
        ZStack {
            HostingWindowFinder { window in
                if let window = window {
                    AppModel.shared.registerWindow(.vdpExplorer, window.windowNumber)
                }
            }

            // Each part is its own view and reads the model inside its own body, so a change
            // to one value (the VDP address or status change on nearly every refresh)
            // re-renders only that part instead of the whole window.
            VStack(alignment: .leading, spacing: 8) {
                VDPHeader(model: model)
                VDPLayerStrip(model: model)
                ExplorerTabs(selection: $model.selectedTab, tabs: model.tabs, title: \.rawValue) { tab in
                    VDPTabContent(model: model, tab: tab)
                        .padding(12)
                }
            }
            .padding(20.0)
            .font(.body.monospaced())
        }
    }
}


private struct VDPTabContent: View {
    let model: VDPViewModel
    let tab: VDPTab

    var body: some View {
        // ExplorerTabs builds only the selected tab
        content
    }

    @ViewBuilder
    private var content: some View {
        switch tab {
        case .registers:
            if let v9938 = model.v9938 {
                V9938RegistersTab(state: v9938)
            } else {
                VDPRegistersTab(model: model)
            }
        case .enhanced:
            ScrollView {
                F18AEnhancedRegisterList(model: model)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        case .palette:
            F18APaletteView(model: model)
        case .status:
            F18AStatusView(model: model)
        case .gpu:
            VDPGPUTab(model: model)
        case .tables:
            VDPTablesTab(model: model)
        case .sprites:
            VDPSpritesTab(model: model)
        case .vram:
            MemoryPoolView(model: model.v9938 != nil ? AppModel.shared.v9938MemoryViewModel : AppModel.shared.vdpMemoryViewModel, id: .vdpExplorer)
        case .memory:
            VDPMemoryMapTab(model: model)
        case .config:
            VDPConfigTab(model: model)
        }
    }
}


/// The chip, mode, address and status, above every tab.
private struct VDPHeader: View {
    @Bindable var model: VDPViewModel

    private var chipText: String {
        switch model.chipType {
        case .f18a, .pico9918, .pico9918Pro:
            guard model.isUnlocked else { return model.chipName + " (locked)" }
            // SR14: the feature level as major and minor nibbles
            return model.chipName + String(format: " (unlocked, v%X.%X)", model.f18aStatus[14] >> 4, model.f18aStatus[14] & 0x0f)
        case .builtIn:
            return "Built-in TMS9918A"
        default:
            return model.chipName
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Chip:").bold()
                Text(verbatim: chipText)
                Spacer()
                Text("Mode:").bold()
                Text(verbatim: model.v9938?.modeName ?? vdpModeName(model.mode))
                Spacer()
                Text("Active Sprites:").bold()
                Text("\(model.numActiveSprites)")
                Spacer()
                // Sized for the longer label, so the row doesn't shift on pause/resume
                Text("Paused, editable").hidden()
                    .overlay(alignment: .trailing) {
                        Text(model.isCPURunning ? "Running" : "Paused, editable")
                            .foregroundStyle(.secondary)
                    }
                if SettingsModel.isDebugEnabled {
                    Toggle(isOn: $model.debug) {
                        Text("Debug Output")
                    }
                    .toggleStyle(.checkbox)
                }
            }
            HStack {
                Text("VDP Address:").bold()
                HexField(value: $model.vdpAddress, isEditable: !model.isCPURunning)
                Spacer()
                Text("Status:").bold()
                Text(verbatim: model.statusReg.hex())
                BitView(label: " Interrupt", value: model.statusReg, bitMask: 0x80)
                BitView(label: " 5th Sprite", value: model.statusReg, bitMask: 0x40)
                Text(verbatim: "\(model.fifthSpriteNumber)".leftPad(toLength: 2))
                    .disabled((model.statusReg & 0x40) == 0)
                BitView(label: " Coincidence", value: model.statusReg, bitMask: 0x20)
            }
        }
    }
}


func vdpModeName(_ mode: TMS9918AVDPMode) -> String {
    ["Graphics 1", "Graphics 2", "Multicolor", "Bitmap Text", "Text", "Bitmap Multicolor",
     "Invalid (6)", "Invalid (7)"][mode.rawValue]
}


/// pico9918-core's layer mask: what the main window leaves out. Hidden for the built-in VDP.
private struct VDPLayerStrip: View {
    let model: VDPViewModel

    var body: some View {
        if let mask = model.layerMask {
            let unlocked = model.isUnlocked
            HStack(spacing: 12) {
                Text("Show:").bold()
                layer("Sprites", .sprites, mask)
                layer("Tile 1", .tile1, mask)
                layer("Tile 2", .tile2, mask, enabled: unlocked)
                layer("Bitmap", .bitmap, mask, enabled: unlocked)
                layer("GM2 Colors", .gm2Colour, mask, enabled: !unlocked)
                layer("GM2 Patterns", .gm2Pattern, mask, enabled: !unlocked)
                Toggle("Ignore Blanking", isOn: Binding(get: { mask.contains(.blanking) },
                                                        set: { model.layerMask = $0 ? mask.union(.blanking) : mask.subtracting(.blanking) }))
                    .toggleStyle(.checkbox)
                Spacer()
            }
            .help("Leaves layers out of the picture only: registers are unchanged, and collision and 5th sprite still report")
        }
    }

    /// Checked = drawn, so the box shows the inverse of the suppress bit.
    private func layer(_ title: String, _ bit: VDPLayerMask, _ mask: VDPLayerMask, enabled: Bool = true) -> some View {
        Toggle(title, isOn: Binding(get: { !mask.contains(bit) },
                                    set: { model.layerMask = $0 ? mask.subtracting(bit) : mask.union(bit) }))
            .toggleStyle(.checkbox)
            .disabled(!enabled)
    }
}


/// R0–R7 with what they select. A TMS9918 has no M3, so no Graphics II.
private struct VDPRegistersTab: View {
    @Bindable var model: VDPViewModel

    private let colorNames = [
        "Transparent (0)", "Black (1)", "Medium Green (2)", "Light Green (3)",
        "Dark Blue (4)", "Light Blue (5)", "Dark Red (6)", "Cyan (7)",
        "Medium Red (8)", "Light Red (9)", "Dark Yellow (A)", "Light Yellow (B)",
        "Dark Green (C)", "Magenta (D)", "Gray (E)", "White (F)"
    ]

    var body: some View {
        VStack(alignment: .leading) {
            VDPRow {
                Text("Register 0:").bold()
                HexField(value: $model.reg0, isEditable: !model.isCPURunning)
                Spacer()
                if (!model.isTMS9918) {
                    BitView(label: " M3", value: model.reg0, bitMask: 0x02)
                }
                BitView(label: " External Video", value: model.reg0, bitMask: 0x01)
            }

            VDPRow {
                Text("Register 1:").bold()
                HexField(value: $model.reg1, isEditable: !model.isCPURunning)
                Spacer()
                BitView(label: " 16K", value: model.reg1, bitMask: 0x80)
                BitView(label: " Blank Off", value: model.reg1, bitMask: 0x40)
                BitView(label: " Int Enable", value: model.reg1, bitMask: 0x20)
                BitView(label: " M1", value: model.reg1, bitMask: 0x10)
                BitView(label: " M2", value: model.reg1, bitMask: 0x08)
                BitView(label: " Size", value: model.reg1, bitMask: 0x02)
                BitView(label: " Mag", value: model.reg1, bitMask: 0x01)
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
                Text(" Sprite Pattern Table:").bold()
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

            if (model.isTMS9918) {
                Text("TMS9918: M3 isn't decoded, so there is no Graphics II and tables use 4K/16K Graphics I addressing.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else if (model.hasF18A) {
                Text("VR8–VR63 are on the Enhanced tab.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }
}



/// The V9938's registers and status, as the chip decodes them.
private struct V9938RegistersTab: View {
    let state: V9938State

    private static let registerNames: [(Int, String)] = [
        (0, "Mode 0"), (1, "Mode 1"), (2, "Name table"), (3, "Color table"), (4, "Pattern table"),
        (5, "Sprite attributes"), (6, "Sprite patterns"), (7, "Text / border color"), (8, "Mode 2"), (9, "Mode 3"),
        (10, "Color table, high"), (11, "Sprite attributes, high"), (12, "Blink colors"), (13, "Blink times"),
        (14, "VRAM page"), (15, "Status select"), (16, "Palette index"), (17, "Indirect register"),
        (18, "Display adjust"), (19, "Interrupt line"), (20, "Color burst 1"), (21, "Color burst 2"),
        (22, "Color burst 3"), (23, "Vertical offset"),
        (32, "Source X, low"), (33, "Source X, high"), (34, "Source Y, low"), (35, "Source Y, high"),
        (36, "Destination X, low"), (37, "Destination X, high"), (38, "Destination Y, low"), (39, "Destination Y, high"),
        (40, "Dots X, low"), (41, "Dots X, high"), (42, "Dots Y, low"), (43, "Dots Y, high"),
        (44, "Color / data"), (45, "Command argument"), (46, "Command"),
    ]
    private static let statusNames = [
        "Interrupt, sprites", "Line interrupt, ID", "Command, blanking", "Collision X, low", "Collision X, high",
        "Collision Y, low", "Collision Y, high", "Color / data", "Border X, low", "Border X, high",
    ]

    var body: some View {
        HStack(alignment: .top, spacing: 40) {
            column("Registers", Self.registerNames.prefix(24).map { ("R#\($0.0)", $0.1, state.registers[$0.0]) })
            column("Command Registers", Self.registerNames.dropFirst(24).map { ("R#\($0.0)", $0.1, state.registers[$0.0]) })
            column("Status", Self.statusNames.enumerated().map { ("S#\($0.offset)", $0.element, state.status[$0.offset]) })
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func column(_ title: String, _ rows: [(String, String, UInt8)]) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).bold()
            ForEach(rows, id: \.0) { row in
                HStack {
                    Text(verbatim: row.0).bold().frame(width: 44, alignment: .leading)
                    Text(verbatim: ">\(row.2.hex())").monospaced()
                    Text(verbatim: row.1).foregroundStyle(.secondary)
                }
            }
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



/// One row per enhanced register the core uses, with what its value selects, like the Registers tab.
/// Names and bits follow pico9918-core's `pico9918.h`.
struct F18AEnhancedRegisterList: View {
    @Bindable var model: VDPViewModel

    private static let rows: [(Int, String)] = [
        (10, "Tile 2 Names"), (11, "Tile 2 Colors"), (15, "Status Select"), (19, "Line Interrupt"),
        (24, "Palette Select"), (25, "T2 H Scroll"), (26, "T2 V Scroll"), (27, "T1 H Scroll"), (28, "T1 V Scroll"),
        (29, "Page Size"), (30, "Sprites a Line"), (31, "Bitmap Control"), (32, "Bitmap Base"), (33, "Bitmap X"),
        (34, "Bitmap Y"), (35, "Bitmap Width"), (36, "Bitmap Height"), (47, "Palette Control"),
        (48, "VRAM Increment"), (49, "Enhanced 1"), (50, "Enhanced 2"), (51, "Sprites a Frame"),
        (54, "GPU PC High"), (55, "GPU PC Low"), (56, "GPU Control"), (57, "Unlock"),
        (58, "Config Index"), (59, "Config Value"), (63, "Flash Control"),
    ]

    var body: some View {
        let isEditable = !model.isCPURunning
        let r = model.f18aRegisters
        VStack(alignment: .leading, spacing: 6) {
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
                ForEach(Self.rows, id: \.0) { register, name in
                    GridRow {
                        Text(verbatim: "VR\(register):").bold()
                        HexField(value: Binding(get: { model.f18aRegisters[register] },
                                                set: { model.setF18ARegister(register, $0) }),
                                 isEditable: isEditable)
                        Text(name).bold()
                        HStack(spacing: 10) { Self.detail(register, r) }
                    }
                }
            }
            Text("VR0–VR7 are on the Registers tab. VR8, VR9, VR12–VR14, VR16–VR18, VR20–VR23, VR37–VR46, VR52, VR53 and VR60–VR62 aren't used. VR58, VR59 and VR63 are PICO9918 only.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private static func address(_ value: Int) -> String { ">" + UInt16(truncatingIfNeeded: value).hex() }

    private static func ecm(_ level: Int) -> String {
        level == 0 ? "off" : "\(level) plane\(level == 1 ? "" : "s"), \(1 << level) colors"
    }

    @ViewBuilder
    private static func detail(_ register: Int, _ r: [UInt8]) -> some View {
        let v = r[register]
        switch register {
        case 10:
            Text(verbatim: "Tile layer 2 name table at \(address(Int(v & 0x0f) << 10))")
        case 11:
            Text(verbatim: "Tile layer 2 color table at \(address(Int(v) << 6))")
        case 15:
            Text(verbatim: "Status reads return SR\(v & 0x0f)")
            BitView(label: "Run", value: v, bitMask: 0x10)
            BitView(label: "Snap", value: v, bitMask: 0x20)
            BitView(label: "Reset", value: v, bitMask: 0x40)
        case 19:
            Text(v == 0 ? "Off" : "Interrupt on scanline \(v)")
        case 24:
            Text(verbatim: "Tile 1: \(v & 0x03)  Tile 2: \((v & 0x0c) >> 2)  Sprites: \((v & 0x30) >> 4)")
        case 25, 27:
            Text(verbatim: "\(v) pixels left")
        case 26, 28:
            Text(verbatim: "\(v) pixels up")
        case 29:
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 10) {
                    BitView(label: "T1 2 Across", value: v, bitMask: 0x02)
                    BitView(label: "T1 2 Down", value: v, bitMask: 0x01)
                    BitView(label: "T2 2 Across", value: v, bitMask: 0x20)
                    BitView(label: "T2 2 Down", value: v, bitMask: 0x10)
                }
                Text(verbatim: "ECM planes apart: tiles \(address(0x800 >> ((Int(v) & 0x0c) >> 2))), sprites \(address(0x800 >> ((Int(v) & 0xc0) >> 6)))")
            }
        case 30:
            Text(verbatim: "\(v) drawn on a scanline")
        case 31:
            BitView(label: "On", value: v, bitMask: 0x80)
            BitView(label: "Over Tiles", value: v, bitMask: 0x40)
            BitView(label: "0 Transparent", value: v, bitMask: 0x20)
            BitView(label: "Fat", value: v, bitMask: 0x10)
            Text(verbatim: "Palette \(v & 0x0f)")
        case 32:
            Text(verbatim: "Bitmap at \(address(Int(v) << 6))")
        case 33:
            Text(verbatim: "Left edge at pixel \(v)")
        case 34:
            Text(verbatim: "Top at row \(v)")
        case 35:
            Text(verbatim: "\(v) pixels wide")
        case 36:
            Text(verbatim: "\(v) rows high")
        case 47:
            BitView(label: "Data Port", value: v, bitMask: 0x80)
            BitView(label: "Auto Increment", value: v, bitMask: 0x40)
            Text(verbatim: "Index \(v & 0x3f)")
        case 48:
            Text(verbatim: "\(Int8(bitPattern: v)) a data port access")
        case 49:
            BitView(label: "Tile 2", value: v, bitMask: 0x80)
            BitView(label: "30 Rows", value: v, bitMask: 0x40)
            BitView(label: "Real Y", value: v, bitMask: 0x08)
            Text(verbatim: "ECM tiles \(ecm(Int(v & 0x30) >> 4)), sprites \(ecm(Int(v & 0x03)))")
        case 50:
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 10) {
                    BitView(label: "Reset", value: v, bitMask: 0x80)
                    BitView(label: "GPU Every Line", value: v, bitMask: 0x40)
                    BitView(label: "GPU Every Frame", value: v, bitMask: 0x20)
                    BitView(label: "T1 Off", value: v, bitMask: 0x10)
                }
                HStack(spacing: 10) {
                    BitView(label: "Report Max Sprite", value: v, bitMask: 0x08)
                    BitView(label: "Scanlines", value: v, bitMask: 0x04)
                    BitView(label: "Attributes per Position", value: v, bitMask: 0x02)
                    BitView(label: "T2 Over T1", value: v, bitMask: 0x01)
                }
            }
        case 51:
            Text(verbatim: "First \(min(Int(v), 32)) sprites processed")
        case 54, 55:
            Text(verbatim: "PC \(address(Int(r[54]) << 8 | Int(r[55])))" + (register == 55 ? "; writing VR55 starts the GPU" : ""))
        case 56:
            BitView(label: "Run", value: v, bitMask: 0x01)
            Text("1 starts the GPU, 0 only loads the PC")
        case 57:
            Text(verbatim: ">1C twice unlocks; anything else locks")
        case 58:
            Text(verbatim: "Selects config byte \(v) for VR59")
        case 59:
            Text(verbatim: "Config byte \(r[58])")
        case 63:
            Text("Flash operation control")
        default:
            EmptyView()
        }
    }
}


/// SR0–SR15, one row each with what the value means, like the Enhanced tab. Editable while paused;
/// the machine rewrites the derived bytes as it runs. Meanings follow pico9918-core's `pico9918.h`.
private struct F18AStatusView: View {
    let model: VDPViewModel

    private static let rows: [(Int, String)] = [
        (0, "Status"), (1, "Identity"), (2, "GPU"), (3, "Raster Line"),
        (4, "Nanos Low"), (5, "Nanos High"), (6, "Micros Low"), (7, "Micros High"),
        (8, "Millis Low"), (9, "Millis High"), (10, "Seconds Low"), (11, "Seconds High"),
        (12, "Config Value"), (13, "Temperature"), (14, "Version"), (15, "Register Value"),
    ]

    var body: some View {
        let s = model.f18aStatus
        let isEditable = !model.isCPURunning
        VStack(alignment: .leading, spacing: 6) {
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
                ForEach(Self.rows, id: \.0) { register, name in
                    GridRow {
                        Text(verbatim: String(format: "SR%d:", register)).bold()
                        HexField(value: Binding(get: { model.f18aStatus[register] },
                                                set: { model.setStatusRegister(register, $0) }),
                                 isEditable: isEditable)
                        Text(name).bold()
                        HStack(spacing: 10) { Self.detail(register, s, model.f18aRegisters) }
                    }
                }
            }
            Text("VR15's low four bits pick which of these a status read returns. SR1's blanking and line bits, SR2, SR3, the SR4–SR11 counters and SR13 are derived: an edit lasts until the machine writes them again.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// A counter split across a low and a high status byte.
    private static func pair(_ s: [UInt8], _ low: Int) -> Int { Int(s[low + 1]) << 8 | Int(s[low]) }

    @ViewBuilder
    private static func detail(_ register: Int, _ s: [UInt8], _ r: [UInt8]) -> some View {
        let v = s[register]
        switch register {
        case 0:
            BitView(label: "Interrupt", value: v, bitMask: 0x80)
            BitView(label: "5th Sprite", value: v, bitMask: 0x40)
            BitView(label: "Coincidence", value: v, bitMask: 0x20)
            Text(verbatim: "Sprite \(v & 0x1f)" + ((r[50] & 0x08) != 0 ? " (highest seen)" : " (fifth on a line)"))
        case 1:
            Text(verbatim: (v & 0xe0) == 0xe0 ? ((v & 0x08) != 0 ? "PICO9918" : "F18A") : "ID >\((v & 0xe0).hex())")
            BitView(label: "Blanking", value: v, bitMask: 0x02)
            BitView(label: "Line Interrupt", value: v, bitMask: 0x01)
        case 2:
            BitView(label: "Running", value: v, bitMask: 0x80)
            Text(verbatim: "GPU program's status >\((v & 0x7f).hex())")
        case 3:
            Text(verbatim: "Drawing line \(v)")
        case 4, 5:
            Text("Nanoseconds: always 0 here")
        case 6, 7:
            Text(verbatim: "\(pair(s, 6)) µs")
        case 8, 9:
            Text(verbatim: "\(pair(s, 8)) ms")
        case 10, 11:
            Text(verbatim: "\(pair(s, 10)) s  (latched by VR15's Snap bit)")
        case 12:
            Text(verbatim: "Config byte \(r[58]) read through VR58 (PICO9918 only)")
        case 13:
            Text(verbatim: String(format: "%.2f °C (PICO9918 only)", Double(v) / 4))
        case 14:
            Text(verbatim: "Feature level \(v >> 4).\(String(v & 0x0f, radix: 16, uppercase: true))")
        case 15:
            Text("Register value latched when the VRAM address was last set")
        default:
            EmptyView()
        }
    }
}


/// The 64 live palette entries. Click one to edit it while paused.
private struct F18APaletteView: View {
    let model: VDPViewModel
    @State private var selected = 0

    var body: some View {
        let palette = model.f18aPalette
        VStack(alignment: .leading, spacing: 2) {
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
                            .frame(width: 28, height: 22)
                            .overlay(Rectangle().stroke(index == selected ? Color.accentColor : Color.secondary.opacity(0.5),
                                                        lineWidth: index == selected ? 2 : 0.5))
                            .help(String(format: "Entry %d: >%03X", index, value))
                            .onTapGesture { selected = index }
                    }
                }
            }
            HStack {
                Text(verbatim: "Entry \(selected):").bold()
                HexField(value: Binding(get: { model.f18aPalette[selected] },
                                        set: { model.setPaletteEntry(selected, $0 & 0x0fff) }),
                         isEditable: !model.isCPURunning)
                Text("(>0RGB)").foregroundStyle(.secondary)
            }
            .padding(.top, 8)
        }
    }
}


#Preview {
    VDPView()
}
