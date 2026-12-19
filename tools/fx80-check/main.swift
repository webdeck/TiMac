// Self-check for TiMac/Emulator/Serial/EpsonFX80.swift.
//   swiftc TiMac/Emulator/Serial/EpsonFX80.swift tools/fx80-check/main.swift -o <scratch>/fx80-check
//   <scratch>/fx80-check <output folder>
// Asserts page count and dots, then writes fx80-sample.png (a sampler page) to look at.

import CoreGraphics
import Foundation
import ImageIO

let esc: UInt8 = 0x1B

func feed(_ p: EpsonFX80, _ s: String) { s.utf8.forEach(p.feed) }
func feed(_ p: EpsonFX80, _ b: [UInt8]) { b.forEach(p.feed) }

func gray(_ image: CGImage, _ x: Int, _ y: Int) -> UInt8 {
    let data = image.dataProvider!.data! as Data
    return data[y * image.bytesPerRow + x]
}

func check(_ ok: Bool, _ what: String) {
    print(ok ? "ok   \(what)" : "FAIL \(what)")
    if !ok { exit(1) }
}

// Text, an ESC K line, FF, more text.
let p = EpsonFX80()
check(!p.hasContent, "new printer is empty")
feed(p, "HELLO\r\n")
feed(p, [esc, UInt8(ascii: "K"), 32, 0] + [UInt8](repeating: 0xFF, count: 32))
feed(p, "\u{0C}page two\r\n")
let pages = p.pages
check(pages.count == 2, "two pages (got \(pages.count))")
check(pages[0].width == 2040 && pages[0].height == 2640, "8.5 x 11 in at 240 dpi")
check(gray(pages[0], 60, 1) == 0, "H's top-left dot")
check(gray(pages[0], 69, 1) == 255, "white inside H's top row")
// ESC K: 60 dpi columns 4/240 in apart, pins 0–7 from y = 36/216 in (40 px).
// Dot centres are solid; the round dots leave lighter corners between them, as on paper.
check((0..<32).allSatisfy { c in (41...63).allSatisfy { gray(pages[0], 60 + 4 * c, $0) < 128 } },
      "ESC K band is solid down every column")
check(gray(pages[0], 190, 52) == 255, "white after the 32 columns")
check(gray(pages[1], 60, 8) == 0, "page 2: p's dot two pins down")
let job = p.endJob()
check(job.count == 2 && !p.hasContent, "endJob returns 2 pages and empties the job")

// A sampler page to eyeball.
let s = EpsonFX80()
feed(s, "Epson FX-80 sampler -- TiMac\r\n\r\n")
feed(s, " !\"#$%&'()*+,-./0123456789:;<=>?\r\n")
feed(s, "@ABCDEFGHIJKLMNOPQRSTUVWXYZ[\\]^_\r\n")
feed(s, "`abcdefghijklmnopqrstuvwxyz{|}~\r\n\r\n")
feed(s, [esc, UInt8(ascii: "E")]); feed(s, "Emphasized "); feed(s, [esc, UInt8(ascii: "F")])
feed(s, [esc, UInt8(ascii: "G")]); feed(s, "Double-strike "); feed(s, [esc, UInt8(ascii: "H")])
feed(s, [esc, UInt8(ascii: "4")]); feed(s, "Italic "); feed(s, [esc, UInt8(ascii: "5")])
feed(s, [esc, UInt8(ascii: "-"), 1]); feed(s, "Underlined"); feed(s, [esc, UInt8(ascii: "-"), 0])
feed(s, "\r\n")
feed(s, [esc, UInt8(ascii: "W"), 1]); feed(s, "Double width"); feed(s, [esc, UInt8(ascii: "W"), 0])
feed(s, "\r\n")
feed(s, [esc, UInt8(ascii: "M")]); feed(s, "Elite: 12 characters per inch, 96 per line."); feed(s, [esc, UInt8(ascii: "P")])
feed(s, "\r\n\u{0F}Condensed: about 17 characters per inch, 137 per line.\u{12}\r\n")
feed(s, "Col1\tTab 8\tTab 16\tTab 24\r\n\r\n")
feed(s, "10 PRINT \"HELLO, WORLD\"\r\n20 GOTO 10\r\n\r\n")
// Bit images: a diamond row at each density.
let diamond: [UInt8] = [0x18, 0x3C, 0x7E, 0xFF, 0xFF, 0x7E, 0x3C, 0x18]
for (cmd, name): (Unicode.Scalar, String) in [("K", "60 dpi"), ("L", "120 dpi"), ("Z", "240 dpi")] {
    feed(s, name.padding(toLength: 10, withPad: " ", startingAt: 0))
    let data = Array(repeating: diamond, count: 20).flatMap { $0 }
    feed(s, [esc, UInt8(ascii: cmd), UInt8(data.count), 0] + data)
    feed(s, [esc, UInt8(ascii: "3"), 24, 0x0A, esc, UInt8(ascii: "2")])   // 8 pins tall
    feed(s, "\r\n")
}
// ESC * 1: a sine wave in 120 dpi.
feed(s, "ESC * 1   ")
let wave = (0..<600).map { UInt8(0x80 >> Int(3.5 + 3.5 * sin(Double($0) / 20))) }
feed(s, [esc, UInt8(ascii: "*"), 1, UInt8(wave.count & 0xFF), UInt8(wave.count >> 8)] + wave)
feed(s, "\r\n\r\n")
feed(s, [esc, UInt8(ascii: "0")]); feed(s, "1/8 inch spacing\r\nline two\r\n"); feed(s, [esc, UInt8(ascii: "2")])
feed(s, [esc, UInt8(ascii: "x"), 1, esc, UInt8(ascii: "Q"), 80]); feed(s, "Unknown ESC x and ESC Q are skipped.\r\n")
feed(s, "\u{0C}")
let sample = s.endJob()
check(sample.count == 1, "sampler is one page")

let dir = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
for (name, image) in [("fx80-sample.png", sample[0]), ("fx80-check-page1.png", pages[0])] {
    let url = dir.appendingPathComponent(name)
    let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, image, [kCGImagePropertyDPIWidth: 240, kCGImagePropertyDPIHeight: 240] as CFDictionary)
    check(CGImageDestinationFinalize(dest), "wrote \(url.path)")
}
print("all checks passed")
