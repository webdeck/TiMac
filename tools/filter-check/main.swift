// Self-check for TiMac/Emulator/DisplayFilter.swift and its shaders. Run it with run.sh.
// Asserts what each filter does to small patterns, then prints GPU times. Optional arguments:
// a PNG to filter and a folder for the results (one PNG per filter, with and without scanlines).

import CoreGraphics
import CoreVideo
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct Pixels {
    let width: Int, height: Int
    var data: [UInt32]      // xRGB

    init(width: Int, height: Int, _ color: (Int, Int) -> UInt32) {
        self.width = width
        self.height = height
        data = (0..<(width * height)).map { color($0 % width, $0 / width) }
    }

    init(_ image: CGImage) {
        self.init(width: image.width, height: image.height) { _, _ in 0 }
        data.withUnsafeMutableBytes { context(on: $0.baseAddress, image.width, image.height).draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height)) }
    }

    var image: CGImage {
        var copy = data
        return copy.withUnsafeMutableBytes { context(on: $0.baseAddress, width, height).makeImage()! }
    }

    subscript(x: Int, y: Int) -> UInt32 { data[y * width + x] & 0xffffff }
}

func context(on data: UnsafeMutableRawPointer?, _ width: Int, _ height: Int) -> CGContext {
    CGContext(data: data, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
              bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue)!
}

func check(_ ok: Bool, _ what: String) {
    print(ok ? "ok   \(what)" : "FAIL \(what)")
    if !ok { exit(1) }
}

func rgb(_ c: UInt32) -> [Int] { [Int(c >> 16 & 255), Int(c >> 8 & 255), Int(c & 255)] }
func near(_ a: UInt32, _ b: UInt32, _ tolerance: Int = 2) -> Bool { zip(rgb(a), rgb(b)).allSatisfy { abs($0 - $1) <= tolerance } }
func saturation(_ c: UInt32) -> Int { rgb(c).max()! - rgb(c).min()! }

func run(_ source: Pixels, _ filter: DisplayFilter, scanlines: Bool = false, darkness: Double = 0.5) -> Pixels {
    Pixels(DisplayFilterRenderer.image(of: source.image, DisplayFilterSettings(filter: filter, scanlines: scanlines, darkness: darkness))!)
}

func save(_ image: CGImage, _ url: URL) {
    let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, image, nil)
    check(CGImageDestinationFinalize(destination), "wrote \(url.lastPathComponent)")
}

check(DisplayFilterRenderer.isAvailable, "every shader compiles")

// A flat color, at both widths
let green: UInt32 = 0x22cc33
for width in [276, 552] {
    let flat = Pixels(width: width, height: 240) { _, _ in green }
    for filter in DisplayFilter.allCases {
        let out = run(flat, filter)
        check(out.width == 1104 && out.height == 960 && out.data.allSatisfy { near($0, green) }, "\(filter.title) keeps a flat color, \(width) wide")
    }
}

// Sharp is a plain 4x enlargement, so its pixels show the picture is the right way up
let spot = Pixels(width: 276, height: 240) { x, y in x == 5 && y == 7 ? 0xffffff : 0 }
let sharp = run(spot, .sharp)
check(sharp[20, 28] == 0xffffff && sharp[23, 31] == 0xffffff && sharp[19, 28] == 0 && sharp[20, 32] == 0, "Sharp puts a pixel in its place")

// Scanlines darken the lower half of each line only
let white = Pixels(width: 276, height: 240) { _, _ in 0xffffff }
let lined = run(white, .sharp, scanlines: true, darkness: 0.75)
check((0..<960).allSatisfy { near(lined[500, $0], $0 % 4 < 2 ? 0xffffff : 0x404040) }, "scanlines darken half of each line by the setting")

// Scale2x twice on a diagonal edge (white where x > y). By hand: the first pass rounds each step's
// two corners, so the edge is a clean staircase at 2x, and the second does the same at 4x.
let diagonal = Pixels(width: 276, height: 240) { x, y in x > y ? 0xffffff : 0 }
let scaled = run(diagonal, .scale4x)
check(Set(scaled.data.map { $0 & 0xffffff }) == [0, 0xffffff], "Scale4x adds no colors")
check((40..<900).allSatisfy { y in
    let edge = (0..<1104).first { scaled[$0, y] != 0 }!
    return abs(edge - (y + 3)) <= 1
}, "Scale4x turns 4-pixel stair-steps into single ones")
check(!(40..<900).allSatisfy { y in
    let sharp = run4(diagonal, y)
    return abs(sharp - (y + 3)) <= 1
}, "(the unfiltered edge fails that check)")
func run4(_ source: Pixels, _ y: Int) -> Int { (0..<276).first { source[$0, y / 4] != 0 }! * 4 }

// The smoothing filters blend that edge, but leave a straight one alone away from it
for filter in [DisplayFilter.hq4x, .twoxSaI] {
    let out = run(diagonal, filter)
    check(Set(out.data.map { $0 & 0xffffff }).count > 2, "\(filter.title) blends a diagonal")
    check(out[1000, 100] == 0xffffff && out[100, 900] == 0, "\(filter.title) leaves the inside alone")
}

// One-pixel stripes: a composite signal takes them for color
let stripes = Pixels(width: 276, height: 240) { x, _ in x % 2 == 0 ? 0xffffff : 0 }
let composite = run(stripes, .tvComposite), soft = run(stripes, .tvSoft)
check((200..<900).contains { saturation(composite[$0, 480]) > 60 }, "TV (Composite) tints one-pixel stripes")
check((200..<900).allSatisfy { saturation(soft[$0, 480]) <= 3 }, "TV (Soft) leaves them gray")
check((1..<960).allSatisfy { composite[500, $0] == composite[500, 0] }, "the fringes are the same on every line")

// GPU time, on a busy picture
var seed: UInt32 = 1
func random() -> UInt32 { seed = seed &* 1664525 &+ 1013904223; return seed >> 8 }
for width in [276, 552] {
    let noise = Pixels(width: width, height: 240) { _, _ in random() % 2 == 0 ? 0xffffff : 0x2244aa }
    for filter in DisplayFilter.allCases {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, 1104, 960, kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferMetalCompatibilityKey: true, kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
        let renderer = DisplayFilterRenderer()!
        check(renderer.setSource(noise.image) && !renderer.setSource(noise.image), "\(filter.title), \(width) wide: a repeated frame is skipped")
        let times = (0..<60).map { _ in
            check2(renderer.draw(DisplayFilterSettings(filter: filter, scanlines: true), to: buffer!))
            return renderer.lastGPUTime * 1000
        }.sorted()
        print(String(format: "     GPU %.2f ms (median), %.2f ms (worst)", times[30], times[59]))
    }
}
func check2(_ ok: Bool) { if !ok { check(false, "drawing") } }

let arguments = CommandLine.arguments
if arguments.count == 3 {
    let source = CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithURL(URL(fileURLWithPath: arguments[1]) as CFURL, nil)!, 0, nil)!
    for filter in DisplayFilter.allCases {
        for scanlines in [false, true] {
            save(DisplayFilterRenderer.image(of: source, DisplayFilterSettings(filter: filter, scanlines: scanlines))!,
                 URL(fileURLWithPath: arguments[2]).appendingPathComponent("\(filter.rawValue)\(scanlines ? "-scanlines" : "").png"))
        }
    }
}
