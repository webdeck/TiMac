//
//  V9938TableRenderer.swift
//  TiMac
//
//  Images of the V9938's tables, bitmap pages and sprites for the VDP Explorer, drawn from a
//  VRAM copy the way pico9918-core draws them.
//

import CoreGraphics
import Foundation


struct V9938TableRenderer {
    /// The 128K
    let vram: [UInt8]
    let registers: V9938Registers
    /// 16 entries of 0x0RGB
    let palette: [UInt16]

    typealias Canvas = VDPTileRenderer.Canvas

    /// Graphic 7's sprite colors, which ignore the palette
    private static let graphic7Sprites: [UInt8] = [
        0x00, 0x01, 0x0C, 0x0D, 0x60, 0x61, 0x6C, 0x6D, 0x9D, 0x03, 0x1C, 0x1F, 0xE0, 0xE3, 0xFC, 0xFF,
    ]

    /// Graphic 7's GGGRRRBB as 0x0RGB
    static func direct(_ value: UInt8) -> UInt16 {
        func widen(_ channel: UInt8) -> UInt16 { UInt16((channel << 1) | (channel >> 2)) }
        return (widen((value >> 2) & 7) << 8) | (widen(value >> 5) << 4) | UInt16(value & 3) * 5
    }

    /// By the address the CPU uses
    private func byte(_ address: Int) -> UInt8 { vram[registers.physical(address)] }

    private var backdrop: Int { Int(registers[7] & 0x0f) }

    // MARK: Character modes

    /// The colors, with 0 showing the backdrop
    private var characterColors: [UInt32] {
        var colors = palette.map(Canvas.pixel)
        colors[0] = colors[backdrop]
        return colors
    }

    /// The name table from its start, without sprites or R#23's scroll. A 212-line screen ends mid-row.
    func nameTable() -> CGImage? {
        let columns = registers.columns
        let cellWidth = registers.isText ? 6 : 8
        var canvas = Canvas(width: columns * cellWidth, height: registers.lines, colors: characterColors)
        for row in 0..<(registers.lines + 7) / 8 {
            for column in 0..<columns {
                let cell = row * columns + column
                let name = Int(byte(registers.nameTable + cell))
                for line in 0..<8 {
                    var (bits, fg, bg) = pattern(name: name, row: row, line: line)
                    if (blinks(cell)) {
                        (fg, bg) = (Int(registers[12] >> 4), Int(registers[12] & 0x0f))
                        fg = fg == 0 ? bg : fg
                    }
                    for x in 0..<cellWidth {
                        canvas.set(column * cellWidth + x, row * 8 + line, (bits & (0x80 >> x)) != 0 ? fg : bg)
                    }
                }
            }
        }
        return canvas.image()
    }

    /// A Text 2 character set to blink, with an on time that shows it
    private func blinks(_ cell: Int) -> Bool {
        guard registers.mode == .text2, (registers[13] & 0xf0) != 0 else { return false }
        return (byte(registers.colorTable + (cell / 8 & registers.colorMask)) & (0x80 >> (cell % 8))) != 0
    }

    /// Every character in a 16×16 grid, Graphic 2 and 3's three banks side by side.
    func patternTable() -> CGImage? {
        let banks = registers.hasBanks ? 3 : 1
        var canvas = Canvas(width: 132 * banks - 4, height: 128, colors: characterColors)
        for bank in 0..<banks {
            for name in 0..<256 {
                for line in 0..<8 {
                    let (bits, fg, bg) = pattern(name: name, row: bank * 8, line: line)
                    for x in 0..<8 {
                        canvas.set(bank * 132 + (name % 16) * 8 + x, (name / 16) * 8 + line,
                                   (bits & (0x80 >> x)) != 0 ? fg : bg)
                    }
                }
            }
        }
        return canvas.image()
    }

    /// The pattern byte and colors of one line of character `name` on screen row `row`.
    private func pattern(name: Int, row: Int, line: Int) -> (UInt8, Int, Int) {
        let r = registers
        let bits: UInt8
        let colors: UInt8
        switch r.mode {
        case .text1, .text2:
            bits = byte(r.patternTable + name * 8 + line)
            colors = r[7]
        case .multicolor:
            bits = 0xf0
            colors = byte(r.patternTable + name * 8 + (row % 4) * 2 + line / 4)
        case .graphic2, .graphic3:
            let offset = (row / 8) * 0x800 + name * 8 + line
            bits = byte(r.patternTable + (offset & r.patternMask))
            colors = byte(r.colorTable + (offset & r.colorMask))
        default:
            bits = byte(r.patternTable + name * 8 + line)
            colors = byte(r.colorTable + name / 8)
        }
        return (bits, Int(colors >> 4), Int(colors & 0x0f))
    }

    // MARK: Bitmap modes

    /// One page's 256 lines, from its start in VRAM.
    func page(_ page: Int) -> CGImage? {
        let r = registers
        // R#8 TP shows color 0 itself, otherwise it's the backdrop
        let isOpaque = (r[8] & 0x20) != 0
        var colors = r.mode == .graphic7 ? (0...255).map { Canvas.pixel(Self.direct($0)) } : palette.map(Canvas.pixel)
        if (!isOpaque && r.mode != .graphic5) {
            colors[0] = r.mode == .graphic7 ? Canvas.pixel(Self.direct(r[7])) : colors[backdrop]
        }
        var canvas = Canvas(width: r.pageWidth, height: 256, colors: colors)
        let bits = r.bitsPerPixel
        let pixelsPerByte = 8 / bits
        let bytesPerLine = r.pageSize / 256
        for y in 0..<256 {
            for column in 0..<bytesPerLine {
                let value = byte(page * r.pageSize + y * bytesPerLine + column)
                for pixel in 0..<pixelsPerByte {
                    var color = Int(value >> (8 - bits * (pixel + 1))) & ((1 << bits) - 1)
                    if (r.mode == .graphic5 && color == 0 && !isOpaque) {
                        // Even and odd dots have a backdrop each
                        color = (backdrop >> (pixel % 2 == 0 ? 2 : 0)) & 3
                    }
                    canvas.set(column * pixelsPerByte + pixel, y, color)
                }
            }
        }
        return canvas.image()
    }

    // MARK: Sprites

    func sprites() -> [VDPSpriteRow] {
        let r = registers
        let size = (r[1] & 0x02) != 0 ? 16 : 8
        var isTerminated = false
        return (0..<32).map { number in
            let at = r.spriteAttributes(number)
            let y = byte(at)
            isTerminated = isTerminated || y == r.spriteTerminator
            let pattern = byte(at + 2)
            let rows = (0..<size).map { r.isSpriteMode2 ? byte(r.spriteColor(number, row: $0)) : byte(at + 3) }
            let reason = r.isText ? "No sprites in this mode"
                : !r.hasSprites ? "R#8's SPD bit turns sprites off"
                : isTerminated ? "At or after the >\(r.spriteTerminator.hex()) terminator: not drawn" : nil
            return VDPSpriteRow(number: number, y: y, x: byte(at + 1), pattern: pattern, color: byte(at + 3),
                                skipReason: reason, image: sprite(pattern: Int(pattern), rows: rows),
                                rowColors: Self.summary(rows), flags: flags(rows))
        }
    }

    /// The colors used, top to bottom: "F", or "2 A F" when rows differ
    private static func summary(_ rows: [UInt8]) -> String {
        var seen: [UInt8] = []
        for color in rows.map({ $0 & 0x0f }) where !seen.contains(color) { seen.append(color) }
        let text = seen.prefix(6).map { String(format: "%X", $0) }.joined(separator: " ")
        return seen.count > 6 ? text + " …" : text
    }

    /// The flags any row sets
    private func flags(_ rows: [UInt8]) -> String {
        let set = rows.reduce(0, |)
        let names: [(UInt8, String)] = registers.isSpriteMode2 ? [(0x80, "EC"), (0x40, "CC"), (0x20, "IC")] : [(0x80, "EC")]
        return names.filter { (set & $0.0) != 0 }.map(\.1).joined(separator: " ")
    }

    /// Unmagnified, two pixels to a dot: Graphic 5 colors a dot's halves apart.
    private func sprite(pattern: Int, rows: [UInt8]) -> CGImage? {
        let size = rows.count
        let base = registers.spritePatternTable + (size == 16 ? pattern & 0xfc : pattern) * 8
        let isOpaque = registers.isSpriteMode2 && (registers[8] & 0x20) != 0
        var colors = registers.mode == .graphic7 ? Self.graphic7Sprites.map { Canvas.pixel(Self.direct($0)) }
            : palette.map(Canvas.pixel)
        // Shifted by one: `Canvas` fills with the first color, here clear, and wants a power of two
        colors = [0] + colors + [UInt32](repeating: 0, count: 15)
        var canvas = Canvas(width: size * 2, height: size * 2, colors: colors)
        for y in 0..<size {
            let color = Int(rows[y] & 0x0f)
            guard color != 0 || isOpaque else { continue }
            let halves = registers.mode == .graphic5 ? [color >> 2, color & 3] : [color, color]
            for x in 0..<size where (byte(base + (x / 8) * 16 + y) & (0x80 >> (x % 8))) != 0 {
                for half in 0..<2 {
                    canvas.set(x * 2 + half, y * 2, halves[half] + 1)
                    canvas.set(x * 2 + half, y * 2 + 1, halves[half] + 1)
                }
            }
        }
        return canvas.image()
    }
}
