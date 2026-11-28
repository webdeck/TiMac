//
//  VDPTablesView.swift
//  TI994A
//
//  The VDP Explorer's Tables tab (the name and pattern tables drawn from VRAM) and Sprites
//  tab (the sprite attribute table with each sprite's pattern).
//

import SwiftUI


struct VDPTablesTab: View {
    let model: VDPViewModel
    @State private var hover: String = " "

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 20) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: "Name Table >\(model.screenBaseAddr.hex())").bold()
                    if let image = model.nameTableImage {
                        Image(decorative: image, scale: 0.5)
                            .interpolation(.none)
                            .onContinuousHover { phase in
                                hover = nameHover(phase, width: CGFloat(image.width) * 2)
                            }
                    }
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: "Pattern Table >\(model.characterPatternBaseAddr.hex())").bold()
                    if let image = model.patternTableImage {
                        // Graphics II's three banks are side by side; scale them to fit
                        let scale: CGFloat = image.width > 200 ? 1 : 2
                        Image(decorative: image, scale: 1 / scale)
                            .interpolation(.none)
                            .onContinuousHover { phase in
                                hover = patternHover(phase, scale: scale)
                            }
                    }
                }
            }
            Text(verbatim: hover)
                .foregroundStyle(.secondary)
            Text("Tile layer 1 only, without sprites. F18A ECM colors, tile layer 2, the bitmap layer and 80 columns are in the main window.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    private func nameHover(_ phase: HoverPhase, width: CGFloat) -> String {
        guard case .active(let point) = phase else { return " " }
        let columns = VDPTileRenderer.columns(model.mode)
        let column = min(columns - 1, max(0, Int(point.x / (width / CGFloat(columns)))))
        let row = min(23, max(0, Int(point.y / 16)))
        let entry = model.nameTableEntry(row: row, column: column)
        return String(format: "Row %d, column %d: >%04X = char %d (>%02X)", row, column, entry.address, entry.name, entry.name)
    }

    private func patternHover(_ phase: HoverPhase, scale: CGFloat) -> String {
        guard case .active(let point) = phase else { return " " }
        let cell = 8 * scale
        let bankWidth = 132 * scale
        let bank = Int(point.x / bankWidth)
        let x = point.x - CGFloat(bank) * bankWidth
        let name = min(15, Int(point.y / cell)) * 16 + min(15, Int(x / cell))
        let address = Int(model.characterPatternBaseAddr) + bank * 0x800 + name * 8
        return String(format: "Char %d (>%02X)%@ at >%04X", name, name, bank > 0 ? " bank \(bank)" : "", address)
    }
}


struct VDPSpritesTab: View {
    let model: VDPViewModel

    private static let colorNames = [
        "Transparent", "Black", "Medium Green", "Light Green", "Dark Blue", "Light Blue", "Dark Red", "Cyan",
        "Medium Red", "Light Red", "Dark Yellow", "Light Yellow", "Dark Green", "Magenta", "Gray", "White"
    ]

    var body: some View {
        let isLarge = (model.reg1 & 0x02) != 0
        let isMagnified = (model.reg1 & 0x01) != 0
        // R30 is the line limit on an unlocked chip; a TMS9918(A) draws four
        let lineLimit = model.hasF18A ? Int(model.f18aRegisters[30]) : 4
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 16) {
                Text(verbatim: "Attributes >\(model.spriteAttributeBaseAddr.hex())").bold()
                Text(verbatim: "Patterns >\(model.spritePatternBaseAddr.hex())").bold()
                Text(isLarge ? "16×16" : "8×8")
                Text(isMagnified ? "Magnified" : "Unmagnified")
                Text("\(lineLimit) per line")
                if (model.hasF18A && model.f18aRegisters[51] < 32) {
                    Text("VR51: first \(model.f18aRegisters[51]) processed")
                }
                if (!model.mode.hasSprites()) {
                    Text("No sprites in this mode").foregroundStyle(.secondary)
                }
            }
            ScrollView {
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 2) {
                    GridRow {
                        Text("#").bold()
                        Text("Y").bold()
                        Text("X").bold()
                        Text("Char").bold()
                        Text("Color").bold()
                        Text("EC").bold()
                        Text("Pattern").bold()
                    }
                    ForEach(model.sprites) { sprite in
                        GridRow {
                            Text(verbatim: "\(sprite.number)".leftPad(toLength: 2))
                            Text(verbatim: ">" + sprite.y.hex())
                            Text(verbatim: ">" + sprite.x.hex())
                            Text(verbatim: ">" + sprite.pattern.hex())
                            Text(verbatim: String(format: "%X ", sprite.color & 0x0f) + Self.colorNames[Int(sprite.color & 0x0f)])
                            Text(sprite.isEarlyClock ? "●" : "○")
                            if let image = sprite.image {
                                Image(decorative: image, scale: 0.5)
                                    .interpolation(.none)
                                    .background(Color.secondary.opacity(0.15))
                            }
                        }
                        .opacity(sprite.skipReason != nil ? 0.35 : 1)
                        .help(sprite.skipReason ?? "")
                    }
                }
            }
        }
    }
}
