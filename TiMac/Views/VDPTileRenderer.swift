//
//  VDPTileRenderer.swift
//  TiMac
//
//  Images of the VRAM tables for the VDP Explorer's Tables and Sprites tabs, drawn from a
//  VRAM copy and R0–R7 the way a TMS9918A draws them. On an unlocked F18A-class chip the
//  first 16 entries of its live palette replace the fixed colours.
//
//  shortcut: F18A ECM tile/sprite colour depths, tile layer 2, the bitmap layer and 80
//  columns aren't drawn here (the main window shows them); add them if the tabs need it.
//

import CoreGraphics
import Foundation


enum VDPTileRenderer {
    /// The TMS9918A's colours as 0x0RGB; entry 0 (transparent) is drawn as R7's backdrop.
    static let classicPalette: [UInt16] = [
        0x000, 0x000, 0x2c3, 0x5d6, 0x54f, 0x76f, 0xd54, 0x4ef,
        0xf54, 0xf76, 0xdc3, 0xed6, 0x2b2, 0xc5c, 0xccc, 0xfff,
    ]

    /// Columns of the name table in this mode.
    static func columns(_ mode: TMS9918AVDPMode) -> Int {
        (mode == .text || mode == .bitmaptext) ? 40 : 32
    }

    /// Width of a character cell in pixels.
    static func cellWidth(_ mode: TMS9918AVDPMode) -> Int {
        (mode == .text || mode == .bitmaptext) ? 6 : 8
    }

    /// The screen (tile layer 1) as the chip draws it, without sprites.
    static func nameTable(vram: [UInt8], registers: [UInt8], palette: [UInt16]) -> CGImage? {
        let tables = VDPRegisterTables(registers: registers)
        let mode = tables.mode
        let cols = columns(mode)
        let cw = cellWidth(mode)
        let width = cols * cw
        let height = 192
        var canvas = Canvas(width: width, height: height, palette: palette, backdrop: Int(registers[7] & 0x0f))
        for row in 0..<24 {
            for col in 0..<cols {
                let name = Int(byte(vram, Int(tables.screenBaseAddr) + row * cols + col))
                for line in 0..<8 {
                    let (bits, fg, bg) = patternLine(vram, tables, registers, name: name, row: row, line: line)
                    for x in 0..<cw {
                        let on = (bits & (0x80 >> x)) != 0
                        canvas.set(col * cw + x, row * 8 + line, on ? fg : bg)
                    }
                }
            }
        }
        return canvas.image()
    }

    /// Every character of the pattern table in a 16×16 grid; Graphics II's three banks side by side.
    static func patternTable(vram: [UInt8], registers: [UInt8], palette: [UInt16]) -> CGImage? {
        let tables = VDPRegisterTables(registers: registers)
        let banks = (tables.mode == .graphics2) ? 3 : 1
        var canvas = Canvas(width: 128 * banks + 4 * (banks - 1), height: 128, palette: palette,
                            backdrop: Int(registers[7] & 0x0f))
        for bank in 0..<banks {
            for name in 0..<256 {
                let ox = bank * 132 + (name % 16) * 8
                let oy = (name / 16) * 8
                for line in 0..<8 {
                    let (bits, fg, bg) = patternLine(vram, tables, registers, name: name, row: bank * 8, line: line)
                    for x in 0..<8 {
                        canvas.set(ox + x, oy + line, (bits & (0x80 >> x)) != 0 ? fg : bg)
                    }
                }
            }
        }
        return canvas.image()
    }

    /// One sprite's pattern, unmagnified, in its colour on transparent.
    static func sprite(vram: [UInt8], registers: [UInt8], palette: [UInt16], pattern: Int, color: Int) -> CGImage? {
        let tables = VDPRegisterTables(registers: registers)
        let isLarge = (registers[1] & 0x02) != 0
        let size = isLarge ? 16 : 8
        let base = Int(tables.spritePatternBaseAddr) + (isLarge ? (pattern & 0xfc) : pattern) * 8
        var canvas = Canvas(width: size, height: size, palette: palette, backdrop: nil)
        for y in 0..<size {
            for x in 0..<size {
                // 16×16: four 8×8 quarters, top-left, bottom-left, top-right, bottom-right
                let quarter = (x / 8) * 16 + (y / 8) * 8
                let bits = byte(vram, base + quarter + (y % 8))
                if ((bits & (0x80 >> (x % 8))) != 0) {
                    canvas.set(x, y, color)
                }
            }
        }
        return canvas.image()
    }

    /// The pattern byte and colours of one line of character `name` on screen row `row`.
    private static func patternLine(_ vram: [UInt8], _ t: VDPRegisterTables, _ registers: [UInt8],
                                    name: Int, row: Int, line: Int) -> (UInt8, Int, Int) {
        switch t.mode {
        case .text, .bitmaptext:
            let base = (t.mode == .bitmaptext) ? Int(t.characterPatternBaseAddr) + Int(UInt16(row / 8 * 0x800) & t.characterPatternBitmapMask) : Int(t.characterPatternBaseAddr)
            return (byte(vram, base + name * 8 + line), Int(registers[7] >> 4), Int(registers[7] & 0x0f))
        case .multicolor, .bitmapmulticolor:
            // Each byte is two 4×4 colour blocks; the line pair picks the byte
            let colors = byte(vram, Int(t.characterPatternBaseAddr) + name * 8 + (row % 4) * 2 + line / 4)
            return (0xf0, Int(colors >> 4), Int(colors & 0x0f))
        case .graphics2:
            let offset = ((row / 8) * 0x800) + name * 8 + line
            let bits = byte(vram, Int(t.characterPatternBaseAddr) + (offset & Int(t.characterPatternBitmapMask)))
            let colors = byte(vram, Int(t.colorBaseAddr) + (offset & Int(t.colorBitmapMask)))
            return (bits, Int(colors >> 4), Int(colors & 0x0f))
        default:
            let bits = byte(vram, Int(t.characterPatternBaseAddr) + name * 8 + line)
            let colors = byte(vram, Int(t.colorBaseAddr) + name / 8)
            return (bits, Int(colors >> 4), Int(colors & 0x0f))
        }
    }

    private static func byte(_ vram: [UInt8], _ address: Int) -> UInt8 {
        vram.isEmpty ? 0 : vram[address & (vram.count - 1)]
    }

    /// 32-bit pixels in the layout the VDPs publish (B, G, R, A in memory).
    struct Canvas {
        let width: Int
        let height: Int
        var pixels: [UInt32]
        let colors: [UInt32]

        /// `backdrop` fills the canvas and stands in for colour 0; nil leaves both transparent.
        init(width: Int, height: Int, palette: [UInt16], backdrop: Int?) {
            var colors = palette.prefix(16).map(Self.pixel)
            colors[0] = backdrop.map { $0 == 0 ? 0xff000000 : colors[$0] } ?? 0
            self.init(width: width, height: height, colors: colors)
        }

        /// `colors` are pixels, a power of two of them; the first fills the canvas.
        init(width: Int, height: Int, colors: [UInt32]) {
            self.width = width
            self.height = height
            self.colors = colors
            pixels = [UInt32](repeating: colors[0], count: width * height)
        }

        /// A 0x0RGB color as an opaque pixel.
        static func pixel(_ rgb: UInt16) -> UInt32 {
            let r = UInt32((rgb >> 8) & 0xf) * 17, g = UInt32((rgb >> 4) & 0xf) * 17, b = UInt32(rgb & 0xf) * 17
            return 0xff000000 | (r << 16) | (g << 8) | b
        }

        mutating func set(_ x: Int, _ y: Int, _ color: Int) {
            guard x < width, y < height else { return }
            pixels[y * width + x] = colors[color & (colors.count - 1)]
        }

        func image() -> CGImage? {
            let data = pixels.withUnsafeBytes { Data($0) }
            guard let provider = CGDataProvider(data: data as CFData) else { return nil }
            return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                           bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                           bitmapInfo: CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue),
                           provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        }
    }
}
