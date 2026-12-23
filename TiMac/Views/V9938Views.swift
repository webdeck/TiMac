//
//  V9938Views.swift
//  TiMac
//
//  The VDP Explorer's V9938 tabs: registers, the command engine, status and the bitmap pages.
//  Decoding follows pico9918-core; registers it only stores say so.
//

import SwiftUI


/// Rows of name, value (editable while paused) and meaning, as the F18A's Enhanced tab has.
private struct V9938Rows<Detail: View>: View {
    let prefix: String
    let rows: [(Int, String)]
    let isEditable: Bool
    var readOnly: Set<Int> = []
    let value: (Int) -> Binding<UInt8>
    @ViewBuilder let detail: (Int) -> Detail

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
            ForEach(rows, id: \.0) { register, name in
                GridRow {
                    Text(verbatim: "\(prefix)\(register):").bold()
                    HexField(value: value(register), isEditable: isEditable && !readOnly.contains(register))
                    Text(name).bold()
                    HStack(spacing: 10) { detail(register) }
                }
            }
        }
    }
}


private struct V9938Note: View {
    let text: String

    var body: some View {
        Text(verbatim: text)
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}


private extension VDPViewModel {
    func v9938Binding(_ register: Int) -> Binding<UInt8> {
        Binding(get: { self.v9938?[register] ?? 0 }, set: { self.setRegister(register, $0) })
    }
}


/// `address` as the CPU sees it, in the five digits of the 128K
private func hex5(_ address: Int) -> String { String(format: ">%05X", address) }


/// R#0–R#23.
struct V9938RegistersTab: View {
    let model: VDPViewModel

    private static let rows: [(Int, String)] = [
        (0, "Mode 0"), (1, "Mode 1"), (2, "Names / Page"), (3, "Colors Low"), (4, "Patterns"),
        (5, "Sprite Attr Low"), (6, "Sprite Patterns"), (7, "Text / Border"), (8, "Mode 2"), (9, "Mode 3"),
        (10, "Colors High"), (11, "Sprite Attr High"), (12, "Blink Colors"), (13, "Blink Times"),
        (14, "VRAM Page"), (15, "Status Select"), (16, "Palette Index"), (17, "Indirect Register"),
        (18, "Display Adjust"), (19, "Interrupt Line"), (20, "Color Burst 1"), (21, "Color Burst 2"),
        (22, "Color Burst 3"), (23, "Vertical Scroll"),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                V9938Rows(prefix: "R#", rows: Self.rows, isEditable: !model.isCPURunning, value: model.v9938Binding) {
                    if let r = model.v9938 { Self.detail($0, r) }
                }
                V9938Note(text: "An edit works as a program's write. After a console reset the high bits of R#0–R#6 are ignored, as a TMS9918A does, until R#8 or above is written. R#32–R#46 are on the Command tab.")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// A low nibble's signed offset: 1–7 one way, 8–15 the other
    private static func adjust(_ nibble: UInt8) -> Int { nibble < 8 ? Int(nibble) : Int(nibble) - 16 }

    @ViewBuilder
    private static func detail(_ register: Int, _ r: V9938Registers) -> some View {
        let v = r[register]
        switch register {
        case 0:
            BitView(label: "M5", value: v, bitMask: 0x08)
            BitView(label: "M4", value: v, bitMask: 0x04)
            BitView(label: "M3", value: v, bitMask: 0x02)
            BitView(label: "Line Int", value: v, bitMask: 0x10)
            BitView(label: "Light Pen Int", value: v, bitMask: 0x20)
            BitView(label: "Digitize", value: v, bitMask: 0x40)
        case 1:
            BitView(label: "Blank Off", value: v, bitMask: 0x40)
            BitView(label: "Int Enable", value: v, bitMask: 0x20)
            BitView(label: "M1", value: v, bitMask: 0x10)
            BitView(label: "M2", value: v, bitMask: 0x08)
            BitView(label: "Size", value: v, bitMask: 0x02)
            BitView(label: "Mag", value: v, bitMask: 0x01)
        case 2:
            if (r.isBitmap) {
                Text(verbatim: "Page \(r.displayedPage) of \(r.pageCount), at \(hex5(r.displayedPage * r.pageSize))")
                if ((v & 0x1f) != 0x1f) {
                    // The low bits mask the line number, so groups of lines repeat
                    Text(verbatim: "Line mask >\(((v << 3) | 7).hex())")
                }
            } else {
                Text(verbatim: hex5(r.nameTable))
            }
        case 3, 10:
            if (r.isBitmap || r.mode == .text1 || r.mode == .multicolor) {
                unused("Not used in this mode")
            } else {
                Text(verbatim: hex5(r.colorTable) + (r.mode == .text2 ? "  (blink bits)" : ""))
                if (r.hasBanks) { Text(verbatim: "Mask \(hex5(r.colorMask))") }
            }
        case 4:
            if (r.isBitmap) {
                unused("Not used in this mode")
            } else {
                Text(verbatim: hex5(r.patternTable))
                if (r.hasBanks) { Text(verbatim: "Mask \(hex5(r.patternMask))") }
            }
        case 5, 11:
            Text(verbatim: hex5(r.spriteAttributes(0)))
            if (r.isSpriteMode2) { Text(verbatim: "Colors \(hex5(r.spriteColor(0, row: 0)))") }
        case 6:
            Text(verbatim: hex5(r.spritePatternTable))
        case 7:
            if (r.mode == .graphic7) {
                Text(verbatim: "Border >\(v.hex()), GGGRRRBB")
            } else {
                Text(verbatim: "Text \(v >> 4)  Border \(v & 0x0f)")
            }
        case 8:
            BitView(label: "Color 0 Shown", value: v, bitMask: 0x20)
            BitView(label: "Sprites Off", value: v, bitMask: 0x02)
            BitView(label: "64K Chips", value: v, bitMask: 0x08)
            BitView(label: "Gray", value: v, bitMask: 0x01)
            BitView(label: "Bus In", value: v, bitMask: 0x10)
            BitView(label: "Mouse", value: v, bitMask: 0x80)
            BitView(label: "Light Pen", value: v, bitMask: 0x40)
        case 9:
            Text(verbatim: "\(r.lines) lines")
            BitView(label: "Interlace", value: v, bitMask: 0x08)
            BitView(label: "Two Pages", value: v, bitMask: 0x04)
            BitView(label: "PAL", value: v, bitMask: 0x02)
            BitView(label: "Clock In", value: v, bitMask: 0x01)
            Text(verbatim: "Sync mode \((v >> 4) & 3)")
        case 12:
            Text(verbatim: "Text \(v >> 4)  Background \(v & 0x0f)")
        case 13:
            Text(verbatim: "On \(Int(v >> 4) * 10) frames, off \(Int(v & 0x0f) * 10)")
        case 14:
            Text(verbatim: "CPU page at \(hex5(Int(v & 7) << 14))")
        case 15:
            Text(verbatim: "A status read returns S#\(v & 0x0f)")
        case 16:
            Text(verbatim: "Next palette write sets entry \(v & 0x0f)")
        case 17:
            Text(verbatim: "Next indirect write sets R#\(v & 0x3f)")
            BitView(label: "No Increment", value: v, bitMask: 0x80)
        case 18:
            Text(verbatim: "Vertical \(adjust(v >> 4))  Horizontal \(adjust(v & 0x0f))")
        case 19:
            Text(verbatim: "Line \(v), counted with R#23's scroll")
        case 20, 21, 22:
            unused("Stored only")
        case 23:
            Text(verbatim: "Line \(v) at the top")
        default:
            EmptyView()
        }
    }

    private static func unused(_ text: String) -> some View {
        Text(text).foregroundStyle(.secondary)
    }
}


/// R#32–R#46 and the command in flight.
struct V9938CommandTab: View {
    let model: VDPViewModel

    private static let rows: [(Int, String)] = [
        (32, "Source X Low"), (33, "Source X High"), (34, "Source Y Low"), (35, "Source Y High"),
        (36, "Dest X Low"), (37, "Dest X High"), (38, "Dest Y Low"), (39, "Dest Y High"),
        (40, "Dots X Low"), (41, "Dots X High"), (42, "Dots Y Low"), (43, "Dots Y High"),
        (44, "Color / Data"), (45, "Argument"), (46, "Command"),
    ]

    private static func name(_ op: UInt8) -> String { V9938Registers.commandName(op) ?? "None" }

    /// The logical operation of the commands that draw dots
    private static func operation(_ value: UInt8) -> String {
        let names = ["Copy", "AND", "OR", "XOR", "NOT"]
        let name = Int(value & 7) < names.count ? names[Int(value & 7)] : "None"
        return (value & 0x08) != 0 ? name + ", color 0 skipped" : name
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            progress
            V9938Rows(prefix: "R#", rows: Self.rows, isEditable: !model.isCPURunning, value: model.v9938Binding) {
                if let r = model.v9938 { Self.detail($0, r) }
            }
            V9938Note(text: "Commands run in Graphic 4 to 7. Editing R#46 doesn't start one, and editing R#44 doesn't feed one. A finished command leaves its Y values and dots here, and 0 as R#46's command.")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var progress: some View {
        let command = model.v9938Command
        HStack(spacing: 16) {
            Text("Engine:").bold()
            if (command.op == 0) {
                Text("Idle")
            } else {
                Text(verbatim: Self.name(command.op))
                if (V9938Registers.hasCommandSource(command.op)) {
                    Text(verbatim: "from \(command.sourceX), \(command.sourceY)")
                }
                if (V9938Registers.hasCommandDestination(command.op)) {
                    Text(verbatim: "to \(command.destinationX), \(command.destinationY)")
                }
            }
        }
    }

    @ViewBuilder
    private static func detail(_ register: Int, _ r: V9938Registers) -> some View {
        let v = r[register]
        switch register {
        case 33, 35, 37, 39, 41, 43:
            // The low byte is the row above
            let mask: UInt8 = register == 33 || register == 37 ? 0x01 : 0x03
            Text(verbatim: "\(Int(v & mask) << 8 | Int(r[register - 1]))")
        case 45:
            BitView(label: "Source Expansion", value: v, bitMask: 0x10)
            BitView(label: "Dest Expansion", value: v, bitMask: 0x20)
            BitView(label: "CPU Expansion", value: v, bitMask: 0x40)
            BitView(label: "Up", value: v, bitMask: 0x08)
            BitView(label: "Left", value: v, bitMask: 0x04)
            BitView(label: "Equal", value: v, bitMask: 0x02)
            BitView(label: "Y Major", value: v, bitMask: 0x01)
        case 46:
            Text(verbatim: name(v >> 4))
            Text(verbatim: "Operation: \(operation(v))")
        default:
            EmptyView()
        }
    }
}


/// S#0–S#9.
struct V9938StatusTab: View {
    let model: VDPViewModel

    private static let rows: [(Int, String)] = [
        (0, "Status"), (1, "Line, Identity"), (2, "Command, Beam"), (3, "Collision X Low"), (4, "Collision X High"),
        (5, "Collision Y Low"), (6, "Collision Y High"), (7, "Color / Data"), (8, "Border X Low"), (9, "Border X High"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            V9938Rows(prefix: "S#", rows: Self.rows, isEditable: !model.isCPURunning, readOnly: [2],
                      value: { register in
                          Binding(get: { model.v9938Status[register] }, set: { model.setStatusRegister(register, $0) })
                      }) {
                Self.detail($0, model.v9938Status, isMode2: model.v9938?.isSpriteMode2 == true)
            }
            V9938Note(text: "R#15 picks which of these a status read returns. S#2 is the engine's and the beam's live state, so it can't be edited. Unused bits read as 1 in S#2, S#4, S#6 and S#9. H Blank flips each time a program reads it.")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private static func detail(_ register: Int, _ s: [UInt8], isMode2: Bool) -> some View {
        let v = s[register]
        switch register {
        case 0:
            BitView(label: "Interrupt", value: v, bitMask: 0x80)
            BitView(label: isMode2 ? "9th Sprite" : "5th Sprite", value: v, bitMask: 0x40)
            BitView(label: "Coincidence", value: v, bitMask: 0x20)
            Text(verbatim: "Sprite \(v & 0x1f)")
        case 1:
            BitView(label: "Line Interrupt", value: v, bitMask: 0x01)
            Text(verbatim: "ID \((v >> 1) & 0x1f)" + ((v & 0x3e) == 0 ? " (V9938)" : ""))
        case 2:
            BitView(label: "Running", value: v, bitMask: 0x01)
            BitView(label: "Transfer", value: v, bitMask: 0x80)
            BitView(label: "Found", value: v, bitMask: 0x10)
            BitView(label: "V Blank", value: v, bitMask: 0x40)
            BitView(label: "H Blank", value: v, bitMask: 0x20)
            BitView(label: "Second Field", value: v, bitMask: 0x02)
        case 4:
            // The chip counts the 12 dots and 8 lines before the picture
            let x = Int(v & 0x01) << 8 | Int(s[3])
            Text(verbatim: x == 0 ? "None" : "\(x): dot \(x - 12)")
        case 6:
            let y = Int(v & 0x03) << 8 | Int(s[5])
            Text(verbatim: y == 0 ? "None" : "\(y): line \(y - 8)")
        case 7:
            Text("POINT's color, or LMCM's next dot")
        case 9:
            Text(verbatim: "SRCH stopped at \(Int(v & 0x01) << 8 | Int(s[8]))")
        default:
            EmptyView()
        }
    }
}


/// Graphic 4 to 7's pages, all of the 128K at once.
struct V9938PagesView: View {
    let model: VDPViewModel
    let registers: V9938Registers
    @State private var hover = " "

    var body: some View {
        let isTwoPages = (registers[9] & 0x04) != 0 || (registers[13] & 0xf0) != 0
        VStack(alignment: .leading, spacing: 8) {
            LazyVGrid(columns: [GridItem(.fixed(256), spacing: 16), GridItem(.fixed(256))], alignment: .leading, spacing: 8) {
                ForEach(Array(model.pageImages.enumerated()), id: \.offset) { page, image in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: "Page \(page) \(hex5(page * registers.pageSize))"
                             + (page == registers.displayedPage ? "  Displayed" : ""))
                            .bold()
                        Image(decorative: image, scale: 1)
                            .resizable()
                            .interpolation(registers.pageWidth > 256 ? .medium : .none)
                            .frame(width: 256, height: 256)
                            .border(page == registers.displayedPage ? Color.accentColor : Color.secondary.opacity(0.4))
                            .onContinuousHover { hover = text($0, page: page) }
                    }
                }
            }
            Text(verbatim: hover)
                .foregroundStyle(.secondary)
            V9938Note(text: "All 256 lines of each page, from line 0: without sprites, R#23's scroll or borders."
                      + (isTwoPages && registers.displayedPage % 2 == 1 ? " Page \(registers.displayedPage - 1) alternates with the displayed one (R#9 or R#13)." : ""))
        }
    }

    private func text(_ phase: HoverPhase, page: Int) -> String {
        guard case .active(let point) = phase else { return " " }
        let r = registers
        let x = min(r.pageWidth - 1, max(0, Int(point.x) * r.pageWidth / 256))
        let y = min(255, max(0, Int(point.y)))
        let pixelsPerByte = 8 / r.bitsPerPixel
        let address = page * r.pageSize + y * r.pageSize / 256 + x / pixelsPerByte
        let value = model.v9938Byte(address)
        let shift = 8 - r.bitsPerPixel * (x % pixelsPerByte + 1)
        let color = (Int(value) >> shift) & ((1 << r.bitsPerPixel) - 1)
        return "Dot \(x), line \(y): \(hex5(address)) = >\(value.hex()), color \(color)"
    }
}


/// A character mode's name and pattern tables.
struct V9938CharactersView: View {
    let model: VDPViewModel
    let registers: V9938Registers
    @State private var hover = " "

    private var cellWidth: CGFloat { registers.mode == .text2 ? 6 : (registers.mode == .text1 ? 12 : 16) }
    private var patternScale: CGFloat { registers.hasBanks ? 1 : 2 }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 20) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: "Name Table \(hex5(registers.nameTable))").bold()
                    if let image = model.nameTableImage {
                        Image(decorative: image, scale: 1)
                            .resizable()
                            .interpolation(.none)
                            .frame(width: cellWidth * CGFloat(registers.columns), height: CGFloat(registers.lines) * 2)
                            .onContinuousHover { hover = nameText($0) }
                    }
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: "Pattern Table \(hex5(registers.patternTable))").bold()
                    if let image = model.patternTableImage {
                        Image(decorative: image, scale: 1 / patternScale)
                            .interpolation(.none)
                            .onContinuousHover { hover = patternText($0) }
                    }
                }
            }
            Text(verbatim: hover)
                .foregroundStyle(.secondary)
            V9938Note(text: "The name table from its first row: without sprites or R#23's scroll."
                      + (registers.mode == .text2 ? " Blinking characters are in R#12's colors." : ""))
        }
    }

    private func nameText(_ phase: HoverPhase) -> String {
        guard case .active(let point) = phase else { return " " }
        let column = min(registers.columns - 1, max(0, Int(point.x / cellWidth)))
        let row = min((registers.lines - 1) / 8, max(0, Int(point.y / 16)))
        let address = registers.nameTable + row * registers.columns + column
        let name = model.v9938Byte(address)
        return "Row \(row), column \(column): \(hex5(address)) = char \(name) (>\(name.hex()))"
    }

    private func patternText(_ phase: HoverPhase) -> String {
        guard case .active(let point) = phase else { return " " }
        let bank = min(registers.hasBanks ? 2 : 0, max(0, Int(point.x / (132 * patternScale))))
        let x = point.x - CGFloat(bank) * 132 * patternScale
        let cell = 8 * patternScale
        let name = min(15, max(0, Int(point.y / cell))) * 16 + min(15, max(0, Int(x / cell)))
        let address = registers.patternTable + ((bank * 0x800 + name * 8) & registers.patternMask)
        return "Char \(name) (>\(UInt8(name).hex()))\(bank > 0 ? " bank \(bank)" : "") at \(hex5(address))"
    }
}
