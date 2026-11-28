//
//  VDPMemoryMapView.swift
//  TI994A
//
//  The VDP Explorer's Memory tab (pico9918-core's whole debug map while an F18A-class chip is
//  unlocked) and Config tab (the PICO9918's 256-byte configuration block, read-only).
//

import SwiftUI


struct VDPMemoryMapTab: View {
    let model: VDPViewModel

    var body: some View {
        // The regions above the dump: beside it, the dump's 16-byte rows wrap
        VStack(alignment: .leading, spacing: 8) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 260), alignment: .leading)], alignment: .leading, spacing: 2) {
                ForEach(model.memoryRegions) { region in
                    HStack {
                        Text(verbatim: String(format: ">%04X–>%04X", region.start, region.end - 1))
                        Text(region.name)
                            .foregroundStyle(region.isEditable ? .primary : .secondary)
                    }
                    .help(region.isEditable ? "Editable while paused" : "Read-only here: edit registers and status on their own tabs")
                }
            }
            // Its window finder stretches it, centering the dump below a gap
            MemoryPoolView(model: AppModel.shared.vdpDebugMemoryViewModel, id: .vdpExplorer)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}


struct VDPConfigTab: View {
    let model: VDPViewModel

    /// Config bytes 0–20 (pico9918_config.h); the rest up to the palette are free.
    private static let fields: [(Int, String)] = [
        (0, "PICO model"), (1, "Hardware version"), (2, "Software version"), (3, "Software patch"),
        (4, "Clock tested"), (5, "Display driver"), (6, "Flash status"), (7, "Prerelease"),
        (8, "CRT scanlines"), (9, "Scanline sprites"), (10, "Clock preset"), (11, "SCART mode"),
        (12, "VDP device"), (13, "Display preference"), (14, "VGA mode"), (15, "VDP base"),
        (16, "Diagnostics"), (17, "Diag: registers"), (18, "Diag: performance"), (19, "Diag: palette"),
        (20, "Diag: address"),
    ]

    var body: some View {
        if let config = model.configBytes {
            HStack(alignment: .top, spacing: 30) {
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 3) {
                    ForEach(Self.fields, id: \.0) { offset, name in
                        GridRow {
                            Text(verbatim: "\(offset)".leftPad(toLength: 2)).foregroundStyle(.secondary)
                            Text(name).bold()
                            Text(verbatim: ">" + config[offset].hex())
                            Text(verbatim: Self.decode(offset, config[offset])).foregroundStyle(.secondary)
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Power-on Palette").bold()
                    ForEach(0..<2, id: \.self) { row in
                        HStack(spacing: 2) {
                            ForEach(0..<8, id: \.self) { column in
                                let index = row * 8 + column
                                // Big-endian, with an alpha nibble above the 12 RGB bits
                                let rgb = ((UInt16(config[128 + index * 2]) << 8) | UInt16(config[129 + index * 2])) & 0x0fff
                                Rectangle()
                                    .fill(Color(red: Double((rgb >> 8) & 0xf) / 15, green: Double((rgb >> 4) & 0xf) / 15,
                                                blue: Double(rgb & 0xf) / 15))
                                    .frame(width: 24, height: 20)
                                    .overlay(Rectangle().stroke(Color.secondary.opacity(0.5), lineWidth: 0.5))
                                    .help(String(format: "Entry %d: >%03X", index, rgb))
                            }
                        }
                    }
                    Text("Read-only. Saved in Application Support/PICO9918/.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(.top, 8)
                }
            }
        }
    }

    private static func decode(_ offset: Int, _ value: UInt8) -> String {
        switch offset {
        case 0: return ["", "RP2040", "RP2350"][Int(min(value, 2))]
        case 1, 2: return String(format: "%d.%d", value >> 4, value & 0x0f)
        case 8, 16, 17, 18, 19, 20: return value != 0 ? "On" : "Off"
        case 11: return value < 4 ? ["PAL 576i", "NTSC 480i", "PAL 288p", "NTSC 240p"][Int(value)] : ""
        case 13: return value < 3 ? ["Auto", "VGA", "SCART"][Int(value)] : ""
        case 14: return value == 0 ? "480p60" : ""
        case 15: return value == 0 ? "TMS9918" : (value == 1 ? "V9938" : "")
        default: return ""
        }
    }
}
