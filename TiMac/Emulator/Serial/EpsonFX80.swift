import CoreGraphics
import Foundation

/// An Epson FX-80 (ESC/P) dot-matrix printer: interprets the byte stream a TI program
/// sends to the emulated printer and draws it as page images.
///
/// The head is addressed on the FX-80's grid, 1/240 inch across and 1/216 inch down;
/// pages come out as 8-bit grayscale `CGImage`s with square pixels at 240 dpi
/// (2040 × 2640 for 8.5 × 11 inches), black dots on white. Pins are 1/72 inch apart.
/// The print line is 8 inches (80 pica columns) centred on the paper.
final class EpsonFX80 {
    static let dpi = 240
    static let pageWidth = 2040            // 8.5 in at 240 dpi
    private static let leftMargin = 60     // centres the 8 in line on 8.5 in paper
    private static let lineWidth = 1920    // 8 in, in 1/240 in
    private static let defaultPageLength = 11 * 216
    private static let defaultTabs = Array(stride(from: 8, to: 136, by: 8))

    private var finished: [CGImage] = []
    private var pixels: [UInt8] = []       // current page, empty until its first dot
    private var pageRows = 0

    private var x = 0                      // 1/240 in from the start of the print line
    private var y = 0                      // 1/216 in from the top of form

    private var emphasized = false, doubleStrike = false, italic = false, underline = false
    private var doubleWidth = false, oneLineWide = false, condensed = false, elite = false
    private var lineSpacing = 36           // 1/216 in
    private var pageLength = EpsonFX80.defaultPageLength
    private var skipPerforation = 0        // 1/216 in at the bottom of the page
    private var tabs = EpsonFX80.defaultTabs

    private enum State {
        case text
        case escape
        case params(UInt8, Int, [UInt8])     // command, bytes needed, bytes so far
        case untilNul(UInt8, [UInt8])
        case graphics(Int, Double)           // columns left, step in 1/240 in
        case skip(Int)
    }
    private var state = State.text

    init() { reset() }

    /// Finished pages plus the current one if it has any dots.
    var pages: [CGImage] {
        hasMarks ? finished + [image(of: pixels, rows: pageRows)] : finished
    }

    var hasContent: Bool { !finished.isEmpty || hasMarks }

    /// Returns all pages, then resets the printer and empties the job.
    func endJob() -> [CGImage] {
        let all = pages
        reset()
        return all
    }

    /// ESC @ settings, head at top of form, empty job.
    func reset() {
        resetSettings()
        finished = []
        pixels = []
        x = 0
        y = 0
        state = .text
    }

    func feed(_ byte: UInt8) {
        switch state {
        case .text:
            if byte >= 0xA0 && byte != 0xFF {
                printChar(byte & 0x7F, forceItalic: true)   // the FX-80's italic upper half
            } else if byte >= 0x80 {
                control(byte & 0x7F)
            } else if byte >= 0x20 && byte < 0x7F {
                printChar(byte, forceItalic: false)
            } else {
                control(byte)
            }
        case .escape:
            escape(byte)
        case .params(let cmd, let need, var buf):
            buf.append(byte)
            if cmd == UInt8(ascii: "C") && buf == [0] {
                state = .params(cmd, 2, buf)                 // ESC C 0 n: n inches
            } else if buf.count < need {
                state = .params(cmd, need, buf)
            } else {
                state = .text
                apply(cmd, buf)
            }
        case .untilNul(let cmd, var buf):
            if byte == 0 {
                state = .text
                if cmd == UInt8(ascii: "D") { tabs = buf.map(Int.init) }
            } else {
                buf.append(byte)
                state = .untilNul(cmd, buf)
            }
        case .graphics(let left, let step):
            column(byte, step: step)
            state = left > 1 ? .graphics(left - 1, step) : .text
        case .skip(let left):
            state = left > 1 ? .skip(left - 1) : .text
        }
    }

    // MARK: - Commands

    private func resetSettings() {
        emphasized = false; doubleStrike = false; italic = false; underline = false
        doubleWidth = false; oneLineWide = false; condensed = false; elite = false
        lineSpacing = 36
        pageLength = Self.defaultPageLength
        skipPerforation = 0
        tabs = Self.defaultTabs
    }

    private func control(_ byte: UInt8) {
        switch byte {
        case 0x08: x = max(0, x - cellWidth)                                  // BS
        case 0x09:                                                          // HT
            let col = x / cellWidth
            if let stop = tabs.first(where: { $0 > col }), stop * cellWidth < Self.lineWidth {
                x = stop * cellWidth
            }
        case 0x0A, 0x0B: lineFeed(lineSpacing)                              // LF, VT (no VT stops)
        case 0x0C: formFeed()                                               // FF
        case 0x0D: x = 0                                                    // CR
        case 0x0E: oneLineWide = true                                       // SO
        case 0x0F: condensed = true                                         // SI
        case 0x12: condensed = false                                        // DC2
        case 0x14: oneLineWide = false                                      // DC4
        case 0x1B: state = .escape
        default: break                                                      // NUL, BEL, CAN, …
        }
    }

    private func escape(_ c: UInt8) {
        state = .text
        switch c {
        case UInt8(ascii: "@"): resetSettings()
        case UInt8(ascii: "E"): emphasized = true
        case UInt8(ascii: "F"): emphasized = false
        case UInt8(ascii: "G"): doubleStrike = true
        case UInt8(ascii: "H"): doubleStrike = false
        case UInt8(ascii: "4"): italic = true
        case UInt8(ascii: "5"): italic = false
        case UInt8(ascii: "M"): elite = true
        case UInt8(ascii: "P"): elite = false
        case UInt8(ascii: "0"): lineSpacing = 27
        case UInt8(ascii: "1"): lineSpacing = 21
        case UInt8(ascii: "2"): lineSpacing = 36
        case UInt8(ascii: "O"): skipPerforation = 0
        case 0x0E: oneLineWide = true
        case 0x0F: condensed = true
        case UInt8(ascii: "K"), UInt8(ascii: "L"), UInt8(ascii: "Y"), UInt8(ascii: "Z"),
             UInt8(ascii: "e"), UInt8(ascii: "f"), UInt8(ascii: "%"), UInt8(ascii: "?"):
            state = .params(c, 2, [])
        case UInt8(ascii: "*"), UInt8(ascii: "^"), UInt8(ascii: "&"), UInt8(ascii: ":"):
            state = .params(c, 3, [])
        case UInt8(ascii: "B"), UInt8(ascii: "D"):
            state = .untilNul(c, [])
        case UInt8(ascii: "b"), UInt8(ascii: "C"):
            state = .params(c, 1, [])
        default:
            if Array("-W3AJNQlRSUw!jsrpiIxkam/".utf8).contains(c) {
                state = .params(c, 1, [])
            }
            // Everything else (ESC 6 7 8 9 < = > # T g, unknown) takes no parameters.
        }
    }

    private func apply(_ cmd: UInt8, _ p: [UInt8]) {
        let n = Int(p[0])
        switch cmd {
        case UInt8(ascii: "-"): underline = n & 1 != 0
        case UInt8(ascii: "W"): doubleWidth = n & 1 != 0
        case UInt8(ascii: "3"): lineSpacing = n
        case UInt8(ascii: "A"): lineSpacing = 3 * n
        case UInt8(ascii: "J"): advance(n)
        case UInt8(ascii: "C"): pageLength = n == 0 ? Int(p[1]) * 216 : n * lineSpacing
        case UInt8(ascii: "N"): skipPerforation = n * lineSpacing
        case UInt8(ascii: "!"):
            elite = n & 0x01 != 0; condensed = n & 0x04 != 0; emphasized = n & 0x08 != 0
            doubleStrike = n & 0x10 != 0; doubleWidth = n & 0x20 != 0
            italic = n & 0x40 != 0; underline = n & 0x80 != 0
        case UInt8(ascii: "K"), UInt8(ascii: "L"), UInt8(ascii: "Y"), UInt8(ascii: "Z"):
            let mode = [UInt8(ascii: "K"): 0, UInt8(ascii: "L"): 1, UInt8(ascii: "Y"): 2][cmd] ?? 3
            startGraphics(mode: mode, count: n + 256 * Int(p[1]))
        case UInt8(ascii: "*"):
            startGraphics(mode: n, count: Int(p[1]) + 256 * Int(p[2]))
        case UInt8(ascii: "^"):                       // 9-pin graphics: not an FX-80 command
            skip(2 * (Int(p[1]) + 256 * Int(p[2])))
        case UInt8(ascii: "&"):                       // download characters: 12 bytes each
            if p[2] >= p[1] { skip(12 * (Int(p[2]) - Int(p[1]) + 1)) }
        case UInt8(ascii: "b"): state = .untilNul(cmd, [])
        default: break
        }
    }

    private func skip(_ count: Int) {
        if count > 0 { state = .skip(count) }
    }

    // MARK: - Paper motion

    private func lineFeed(_ amount: Int) {
        x = 0
        oneLineWide = false
        advance(amount)
    }

    private func advance(_ amount: Int) {
        y += amount
        if skipPerforation > 0 && y > pageLength - skipPerforation {
            formFeed()
        }
        while y >= pageLength {
            endPage()
            y -= pageLength
        }
    }

    private func formFeed() {
        x = 0
        oneLineWide = false
        endPage()   // shortcut: a form feed on a page with no dots ejects no blank sheet
        y = 0
    }

    private func endPage() {
        guard hasMarks else { return }
        finished.append(image(of: pixels, rows: pageRows))
        pixels = []
    }

    // MARK: - Printing

    private var hasMarks: Bool { !pixels.isEmpty }

    /// Character cell in 1/240 in: pica 10 cpi, elite 12 cpi, condensed about 17 cpi.
    private var cellWidth: Int {
        (elite ? 20 : condensed ? 14 : 24) * (doubleWidth || oneLineWide ? 2 : 1)
    }

    private func printChar(_ c: UInt8, forceItalic: Bool) {
        let w = cellWidth
        if x + w > Self.lineWidth { lineFeed(lineSpacing) }   // the FX-80 wraps a full line
        let glyph = Self.font[Int(c) - 0x20]
        let drop = Self.descenders.contains(c) ? 2 : 0
        let step = Double(w) / 6
        let slant = italic || forceItalic
        let wide = doubleWidth || oneLineWide
        for (row, bits) in glyph.enumerated() {
            let pin = row + drop
            let shift = slant ? Double(6 - pin) * Double(w) / 24 : 0
            for col in 0..<5 where bits & (0x10 >> col) != 0 {
                let px = Double(x) + Double(col) * step + shift
                strike(px, pin)
                if emphasized || wide { strike(px + step / 2, pin) }
            }
        }
        if underline {
            for ux in stride(from: 0, to: w, by: 2) { strike(Double(x + ux), 8) }
        }
        x += w
    }

    private func strike(_ px: Double, _ pin: Int) {
        dot(px, y + 3 * pin)
        if doubleStrike { dot(px, y + 3 * pin + 1) }
    }

    private func startGraphics(mode: Int, count: Int) {
        // Dots per inch for ESC * modes 0–6; ESC K, L, Y, Z are modes 0–3.
        let dpi: [Double] = [60, 120, 120, 240, 80, 72, 90]
        guard count > 0 else { return }
        graphicsX = Double(x)
        state = .graphics(count, 240 / dpi[min(max(mode, 0), 6)])
    }

    private var graphicsX = 0.0             // fractional head position during bit images

    private func column(_ bits: UInt8, step: Double) {
        if graphicsX + step <= Double(Self.lineWidth) {
            for pin in 0..<8 where bits & (0x80 >> pin) != 0 { dot(graphicsX, y + 3 * pin) }
        }
        graphicsX += step
        x = Int(graphicsX.rounded())
    }

    // MARK: - Page bitmap

    /// One pin's dot: about 1/72 in across, slightly soft at the edges.
    private static let stamp: [[UInt8]] = [
        [200, 60, 60, 200],
        [60, 0, 0, 60],
        [60, 0, 0, 60],
        [200, 60, 60, 200],
    ]

    /// Strikes a dot at `px` (1/240 in along the line) and `py` (1/216 in from top of form).
    private func dot(_ px: Double, _ py: Int) {
        if pixels.isEmpty {
            pageRows = (pageLength * 10 + 8) / 9                 // 1/216 in → 1/240 in
            pixels = [UInt8](repeating: 255, count: Self.pageWidth * pageRows)
        }
        let cx = Self.leftMargin + Int(px.rounded()) - 1
        let cy = Int((Double(py) * 10 / 9).rounded())
        for (dy, line) in Self.stamp.enumerated() {
            let row = cy + dy
            guard row >= 0 && row < pageRows else { continue }
            for (dx, v) in line.enumerated() {
                let col = cx + dx
                guard col >= 0 && col < Self.pageWidth else { continue }
                let i = row * Self.pageWidth + col
                pixels[i] = min(pixels[i], v)
            }
        }
    }

    private func image(of bytes: [UInt8], rows: Int) -> CGImage {
        let provider = CGDataProvider(data: Data(bytes) as CFData)!
        return CGImage(width: Self.pageWidth, height: rows, bitsPerComponent: 8, bitsPerPixel: 8,
                       bytesPerRow: Self.pageWidth, space: CGColorSpaceCreateDeviceGray(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true,
                       intent: .defaultIntent)!
    }

    // MARK: - Font

    /// Letters printed two pins lower, using the bottom pins for their tails.
    private static let descenders = Set("gpqy_".utf8)

    /// 5×7 dot patterns for 0x20–0x7E, top row first; row 0 is pin 1.
    private static let font: [[UInt8]] = [
        "00000 00000 00000 00000 00000 00000 00000", // space
        "00100 00100 00100 00100 00100 00000 00100", // !
        "01010 01010 01010 00000 00000 00000 00000", // "
        "01010 01010 11111 01010 11111 01010 01010", // #
        "00100 01111 10100 01110 00101 11110 00100", // $
        "11000 11001 00010 00100 01000 10011 00011", // %
        "01100 10010 10100 01000 10101 10010 01101", // &
        "00100 00100 01000 00000 00000 00000 00000", // '
        "00010 00100 01000 01000 01000 00100 00010", // (
        "01000 00100 00010 00010 00010 00100 01000", // )
        "00000 00100 10101 01110 10101 00100 00000", // *
        "00000 00100 00100 11111 00100 00100 00000", // +
        "00000 00000 00000 00000 01100 00100 01000", // ,
        "00000 00000 00000 11111 00000 00000 00000", // -
        "00000 00000 00000 00000 00000 01100 01100", // .
        "00000 00001 00010 00100 01000 10000 00000", // /
        "01110 10001 10011 10101 11001 10001 01110", // 0
        "00100 01100 00100 00100 00100 00100 01110", // 1
        "01110 10001 00001 00010 00100 01000 11111", // 2
        "11111 00010 00100 00010 00001 10001 01110", // 3
        "00010 00110 01010 10010 11111 00010 00010", // 4
        "11111 10000 11110 00001 00001 10001 01110", // 5
        "00110 01000 10000 11110 10001 10001 01110", // 6
        "11111 00001 00010 00100 01000 01000 01000", // 7
        "01110 10001 10001 01110 10001 10001 01110", // 8
        "01110 10001 10001 01111 00001 00010 01100", // 9
        "00000 01100 01100 00000 01100 01100 00000", // :
        "00000 01100 01100 00000 01100 00100 01000", // ;
        "00010 00100 01000 10000 01000 00100 00010", // <
        "00000 00000 11111 00000 11111 00000 00000", // =
        "01000 00100 00010 00001 00010 00100 01000", // >
        "01110 10001 00001 00010 00100 00000 00100", // ?
        "01110 10001 00001 01101 10101 10101 01110", // @
        "01110 10001 10001 11111 10001 10001 10001", // A
        "11110 10001 10001 11110 10001 10001 11110", // B
        "01110 10001 10000 10000 10000 10001 01110", // C
        "11100 10010 10001 10001 10001 10010 11100", // D
        "11111 10000 10000 11110 10000 10000 11111", // E
        "11111 10000 10000 11110 10000 10000 10000", // F
        "01110 10001 10000 10111 10001 10001 01111", // G
        "10001 10001 10001 11111 10001 10001 10001", // H
        "01110 00100 00100 00100 00100 00100 01110", // I
        "00111 00010 00010 00010 00010 10010 01100", // J
        "10001 10010 10100 11000 10100 10010 10001", // K
        "10000 10000 10000 10000 10000 10000 11111", // L
        "10001 11011 10101 10101 10001 10001 10001", // M
        "10001 10001 11001 10101 10011 10001 10001", // N
        "01110 10001 10001 10001 10001 10001 01110", // O
        "11110 10001 10001 11110 10000 10000 10000", // P
        "01110 10001 10001 10001 10101 10010 01101", // Q
        "11110 10001 10001 11110 10100 10010 10001", // R
        "01111 10000 10000 01110 00001 00001 11110", // S
        "11111 00100 00100 00100 00100 00100 00100", // T
        "10001 10001 10001 10001 10001 10001 01110", // U
        "10001 10001 10001 10001 10001 01010 00100", // V
        "10001 10001 10001 10101 10101 10101 01010", // W
        "10001 10001 01010 00100 01010 10001 10001", // X
        "10001 10001 10001 01010 00100 00100 00100", // Y
        "11111 00001 00010 00100 01000 10000 11111", // Z
        "01110 01000 01000 01000 01000 01000 01110", // [
        "00000 10000 01000 00100 00010 00001 00000", // backslash
        "01110 00010 00010 00010 00010 00010 01110", // ]
        "00100 01010 10001 00000 00000 00000 00000", // ^
        "00000 00000 00000 00000 00000 00000 11111", // _ (drops to pin 9)
        "01000 00100 00010 00000 00000 00000 00000", // `
        "00000 00000 01110 00001 01111 10001 01111", // a
        "10000 10000 10110 11001 10001 10001 11110", // b
        "00000 00000 01110 10000 10000 10001 01110", // c
        "00001 00001 01101 10011 10001 10001 01111", // d
        "00000 00000 01110 10001 11111 10000 01110", // e
        "00110 01001 01000 11100 01000 01000 01000", // f
        "01111 10001 10001 01111 00001 10001 01110", // g (descender)
        "10000 10000 10110 11001 10001 10001 10001", // h
        "00100 00000 01100 00100 00100 00100 01110", // i
        "00010 00000 00110 00010 00010 10010 01100", // j
        "10000 10000 10010 10100 11000 10100 10010", // k
        "01100 00100 00100 00100 00100 00100 01110", // l
        "00000 00000 11010 10101 10101 10101 10101", // m
        "00000 00000 10110 11001 10001 10001 10001", // n
        "00000 00000 01110 10001 10001 10001 01110", // o
        "11110 10001 10001 11110 10000 10000 10000", // p (descender)
        "01111 10001 10001 01111 00001 00001 00001", // q (descender)
        "00000 00000 10110 11001 10000 10000 10000", // r
        "00000 00000 01111 10000 01110 00001 11110", // s
        "01000 01000 11100 01000 01000 01001 00110", // t
        "00000 00000 10001 10001 10001 10011 01101", // u
        "00000 00000 10001 10001 10001 01010 00100", // v
        "00000 00000 10001 10001 10101 10101 01010", // w
        "00000 00000 10001 01010 00100 01010 10001", // x
        "10001 10001 10001 01111 00001 10001 01110", // y (descender)
        "00000 00000 11111 00010 00100 01000 11111", // z
        "00010 00100 00100 01000 00100 00100 00010", // {
        "00100 00100 00100 00100 00100 00100 00100", // |
        "01000 00100 00100 00010 00100 00100 01000", // }
        "00000 00000 01000 10101 00010 00000 00000", // ~
    ].map { $0.split(separator: " ").map { UInt8($0, radix: 2)! } }
}
