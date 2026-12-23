//
//  VideoDisplayProcessor.swift
//  TiMac
//
//  The VDP the console is fitted with: the built-in TMS9918A (TMS9918AVDP) or one of
//  pico9918-core's personalities (PICO9918VDP), chosen in Settings.
//

import Foundation
import CoreGraphics
import os


/// A finished frame, handed from the VDP's render thread to the UI.
struct VDPFrame {
    let counter: Int
    /// nil while the screen is blanked and the VDP draws only the border (built-in VDP).
    let image: CGImage?
    /// Register 7's background colour, for the border layer the built-in VDP leaves to the UI.
    let backgroundColorNumber: Int
    let isScreenBlanked: Bool
    /// The image is the whole screen, border included (pico9918-core), so the UI draws no border.
    let includesBorder: Bool
    /// Time from the start of the frame to the end of rendering.
    let renderTimeNanoseconds: UInt64
}


/// What the rest of the emulator uses of a VDP. Port access and resets run on the CPU thread;
/// frames are rendered on the VDP's own render thread, which never runs on the CPU thread.
/// The F18A personality's state, for the VDP Explorer: read without side effects while the
/// chip is unlocked (F18A, PICO9918 and PICO9918 PRO).
struct F18AState: Equatable {
    /// VR0–VR63, as stored (not folded to three bits as a locked chip decodes them).
    var registers = [UInt8](repeating: 0, count: 64)
    /// SR0–SR15, read without clearing any flags.
    var status = [UInt8](repeating: 0, count: 16)
    /// The 64 palette entries, 0x0RGB.
    var palette = [UInt16](repeating: 0, count: 64)

    var gpuPC: UInt16 = 0
    var gpuStatus: UInt16 = 0
    /// R0–R15 of the GPU.
    var gpuRegisters = [UInt16](repeating: 0, count: 16)
    /// A GPU trigger is waiting (`pico9918_debug_gpu_armed`).
    var isGPUArmed = false
    /// SR2 bit 7: a GPU program is running.
    var isGPURunning: Bool { (status[2] & 0x80) != 0 }
}


/// The V9938's registers, for the VDP Explorer: read without side effects.
struct V9938State: Equatable {
    /// R#0–R#46, as the chip decodes them
    var registers = [UInt8](repeating: 0, count: 47)
    /// S#0–S#9
    var status = [UInt8](repeating: 0, count: 10)

    /// M5 M4 M3 M2 M1
    private var modeBits: UInt8 {
        ((registers[0] & 0x0E) << 1) | ((registers[1] & 0x08) >> 2) | ((registers[1] & 0x10) >> 4)
    }
    var isText80: Bool { modeBits == 0x09 }
    var isText: Bool { isText80 || modeBits == 0x01 }
    var isCharacterMode: Bool { isText || modeBits == 0x00 }
    /// Where the name table starts in the 128K, as the character modes use R#2
    var nameTable: Int { Int(registers[2] & (isText80 ? 0x7C : 0x7F)) << 10 }
    /// 212 lines rather than 192
    var is212Lines: Bool { (registers[9] & 0x80) != 0 }

    var modeName: String {
        switch modeBits {
        case 0x00: return "Graphic 1"
        case 0x01: return "Text 1"
        case 0x02: return "Multicolor"
        case 0x04: return "Graphic 2"
        case 0x08: return "Graphic 3"
        case 0x09: return "Text 2"
        case 0x0C: return "Graphic 4"
        case 0x10: return "Graphic 5"
        case 0x14: return "Graphic 6"
        case 0x1C: return "Graphic 7"
        default:   return "Invalid"
        }
    }
}


/// A span of pico9918-core's debug memory map (`pico9918_debug_region`).
struct VDPDebugRegion: Equatable, Identifiable {
    static let readable: UInt32 = 0x01
    static let writable: UInt32 = 0x02
    static let registers: UInt32 = 0x04
    static let status: UInt32 = 0x08
    static let palette: UInt32 = 0x10

    let start: Int
    /// Exclusive.
    let end: Int
    let flags: UInt32
    var id: Int { start }

    var name: String {
        if ((flags & Self.registers) != 0) { return "Registers VR0–VR63" }
        if ((flags & Self.status) != 0) { return "Status SR0–SR15" }
        if ((flags & Self.palette) != 0) { return "Palette RAM" }
        if (start < 0x4000) { return end > 0x4000 ? "VRAM, GPU RAM" : "VRAM" }
        return (flags & Self.writable) != 0 ? "GPU RAM" : "Read-only"
    }

    /// `pico9918_debug_write` refuses the register and status windows.
    var isEditable: Bool {
        (flags & Self.writable) != 0 && (flags & (Self.registers | Self.status)) == 0
    }
}


/// The layers pico9918-core can leave out of the picture (`PICO9918_SUPPRESS_*`). A view
/// over the renderer: no register changes, and collision and fifth-sprite status still report.
struct VDPLayerMask: OptionSet, Hashable {
    let rawValue: UInt32
    static let sprites = VDPLayerMask(rawValue: 0x01)
    static let tile1 = VDPLayerMask(rawValue: 0x02)
    static let tile2 = VDPLayerMask(rawValue: 0x04)
    static let bitmap = VDPLayerMask(rawValue: 0x08)
    static let gm2Colour = VDPLayerMask(rawValue: 0x10)
    static let gm2Pattern = VDPLayerMask(rawValue: 0x20)
    static let blanking = VDPLayerMask(rawValue: 0x40)
}


protocol VideoDisplayProcessor: AnyObject {
    /// The chip's name, for the VDP Explorer.
    var chipName: String { get }
    /// An F18A-class chip has been unlocked by the program.
    var isUnlocked: Bool { get }
    /// The F18A registers, status, palette and GPU, or nil unless an F18A-class chip is unlocked.
    var f18aState: F18AState? { get }

    /// The V9938's registers and status, or nil unless one answers.
    var v9938State: V9938State? { get }

    /// The 16K VRAM the CPU sees, for the VRAM view.
    var vram: MemoryPool { get }
    var address: UInt16 { get set }
    /// R0–R7.
    var registers: [UInt8] { get }
    /// Read-only, and reading it doesn't clear flags. The VDP alone sets and clears its status.
    var statusRegister: UInt8 { get }
    var numActiveSprites: Int { get }
    var debug: Bool { get set }

    func setRegister(_ register: Int, _ value: UInt8)

    func mappedRead(_ portAddress: UInt16, instruction: TMS9900Instruction?) -> UInt8
    func mappedWrite(_ portAddress: UInt16, _ value: UInt8, instruction: TMS9900Instruction?)

    /// `portAddress` is a V9938's palette or indirect register port, not the data or address port.
    func isV9938Port(_ portAddress: UInt16) -> Bool
    /// The VRAM address of the data port's next write, or of the byte its next read returns, which was
    /// fetched ahead. Past >3FFF on a V9938.
    func dataPortAddress(readAhead: Bool) -> Int

    /// The RESET line: registers and status cleared, VRAM kept. Publishes a frame.
    func reset()
    /// Renders one whole frame now (single step while paused).
    func stepFrame()
    /// A VRAM view edit while paused. The screen shows it from the next frame (Step or Resume).
    func pokeVRAM(_ address: Int, _ value: UInt8)
    /// The 16K VRAM as the CPU has just left it. `vram` can be a copy refreshed once a frame
    /// (pico9918-core), so code that must see the latest write (the TI BASIC Explorer and
    /// breakpoints) reads this instead.
    func liveVRAM() -> [UInt8]

    var isRenderLoopRunning: Bool { get }
    func startRenderLoop()
    func stopRenderLoop()
    /// The most recent finished frame, or nil if the caller has already seen it.
    func latestFrame(ifNewerThan counter: Int) -> VDPFrame?

    /// Taken out of the console: stops rendering and releases its interrupt line.
    func detach()

    // MARK: Debugger (pico9918-core only; the extension below gives the built-in VDP none of it)

    /// Layers left out of the picture, or nil when the chip can't (built-in VDP).
    var layerMask: VDPLayerMask? { get set }
    /// SR0–SR15 edit, while paused. Bytes the machine derives revert as it runs.
    func setStatusRegister(_ register: Int, _ value: UInt8)
    /// A palette entry (0x0RGB), while paused.
    func setPaletteEntry(_ index: Int, _ rgb: UInt16)
    func setGPUPC(_ pc: UInt16)
    func setGPUStatus(_ status: UInt16)
    func setGPURegister(_ register: Int, _ value: UInt16)
    /// Runs up to `count` GPU instructions now, while paused.
    func stepGPU(_ count: Int)
    /// The whole debug map (VRAM, GPU RAM, palette, registers, status) while an F18A-class chip
    /// is unlocked, refreshed after every frame; nil otherwise.
    var debugMemory: MemoryPool? { get }
    var debugRegions: [VDPDebugRegion] { get }
    func debugWrite(_ address: Int, _ value: UInt8)
    /// The PICO9918 configuration block (256 bytes), or nil for other chips.
    var configBytes: [UInt8]? { get }

    // MARK: Saved state (paused only)

    /// The chip's state for a saved state file.
    func saveState() throws -> Data
    /// Puts back a state from `saveState()` of the same chip, and publishes a frame of it.
    func restoreState(_ data: Data) throws
}


extension VideoDisplayProcessor {
    /// False in the bitmap and multicolor modes, whose name table isn't text.
    var showsText: Bool {
        if let v9938 = v9938State { return v9938.isCharacterMode }
        // A TMS9918 doesn't decode M3
        let isBitmap = ((registers[0] & 0x02) != 0) && (VDP.currentType != .tms9918)
        return !isBitmap && (is80Columns || ((registers[1] & 0x08) == 0))
    }

    /// Only the F18A-class chips decode M4, locked or not.
    private var is80Columns: Bool {
        ((registers[0] & 0x04) != 0) && [.f18a, .pico9918, .pico9918Pro].contains(VDP.currentType)
    }

    /// The name table as text. TI BASIC and Extended BASIC store characters >60 higher; the offset
    /// that leaves more printable characters wins (BASIC's blank is >80, which only the offset makes
    /// a space). Their edge character (31) fills the margins and shows as a space, the cursor (30) as _.
    func screenText() -> String {
        if let v9938 = v9938State {
            return screenText(vram: Array(PICO9918VDP.shared.v9938VRAM.bytes), base: v9938.nameTable,
                              columns: v9938.isText80 ? 80 : v9938.isText ? 40 : 32, rowCount: v9938.is212Lines ? 26 : 24)
        }
        let registers = self.registers
        let columns = is80Columns ? 80 : ((registers[1] & 0x10) != 0 ? 40 : 32)
        let rowCount = ((f18aState?.registers[49] ?? 0) & 0x40) != 0 ? 30 : 24
        // A locked chip masks the 80-column table's address to 4K steps
        let base = Int(registers[2] & (is80Columns && !isUnlocked ? 0x0C : 0x0F)) * 0x400
        return screenText(vram: Array(vram.bytes), base: base, columns: columns, rowCount: rowCount)
    }

    private func screenText(vram: [UInt8], base: Int, columns: Int, rowCount: Int) -> String {
        let names = (0..<(columns * rowCount)).map { vram[(base + $0) & (vram.count - 1)] }
        func isPrintable(_ byte: UInt8) -> Bool { (0x20...0x7E).contains(byte) }
        let offset: UInt8 = names.filter { isPrintable($0 &- 0x60) }.count > names.filter(isPrintable).count ? 0x60 : 0
        let rows = (0..<rowCount).map { row -> String in
            let line = String(names[(row * columns)..<((row + 1) * columns)].map { byte -> Character in
                let character = byte &- offset
                if (offset != 0) && (character == 31) { return " " }
                if (offset != 0) && (character == 30) { return "_" }
                return isPrintable(character) ? Character(UnicodeScalar(character)) : "·"
            })
            return line.replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
        }
        return rows.joined(separator: "\n")
    }

    var v9938State: V9938State? { nil }
    func isV9938Port(_ portAddress: UInt16) -> Bool { false }
    func dataPortAddress(readAhead: Bool) -> Int {
        (Int(address) - (readAhead ? 1 : 0)) & 0x3fff
    }

    /// The built-in VDP's `vram` is its memory
    func liveVRAM() -> [UInt8] {
        Array(vram.bytes.prefix(0x4000))
    }
    var layerMask: VDPLayerMask? {
        get { nil }
        set {}
    }
    func setStatusRegister(_ register: Int, _ value: UInt8) {}
    func setPaletteEntry(_ index: Int, _ rgb: UInt16) {}
    func setGPUPC(_ pc: UInt16) {}
    func setGPUStatus(_ status: UInt16) {}
    func setGPURegister(_ register: Int, _ value: UInt16) {}
    func stepGPU(_ count: Int) {}
    var debugMemory: MemoryPool? { nil }
    var debugRegions: [VDPDebugRegion] { [] }
    func debugWrite(_ address: Int, _ value: UInt8) {}
    var configBytes: [UInt8]? { nil }
}


/// The VDPs Settings offers.
enum VDPType: String, CaseIterable, Identifiable {
    case builtIn
    case tms9918
    case tms9918a
    case f18a
    case pico9918
    case pico9918Pro
    case v9938

    var id: String { rawValue }

    var title: String {
        switch self {
        case .builtIn:     return "Built-in TMS9918A"
        case .tms9918:     return "TMS9918 (pico9918-core)"
        case .tms9918a:    return "TMS9918A (pico9918-core)"
        case .f18a:        return "F18A (pico9918-core)"
        case .pico9918:    return "PICO9918 (pico9918-core)"
        case .pico9918Pro: return "PICO9918 PRO (pico9918-core)"
        case .v9938:       return "V9938 (pico9918-core)"
        }
    }

    static let defaultsKey = "VDPType"
    static let defaultType = VDPType.tms9918a

    static var saved: VDPType {
        UserDefaults.standard.string(forKey: defaultsKey).flatMap(VDPType.init(rawValue:)) ?? defaultType
    }
}


/// The VDP in the console. It's changed only by `select(_:)`, inside a system reset.
enum VDP {
    private static let lock = OSAllocatedUnfairLock()
    // The TI-99/4 has a TMS9918 whatever Settings says (`Console.vdpType(for:)`)
    private static var selected: VideoDisplayProcessor = make(selectedType)
    private static var selectedType = Console.vdpType(for: Console.current)

    /// Read from any thread (the UI reads it every refresh).
    static var current: VideoDisplayProcessor {
        lock.withLockUnchecked { selected }
    }

    static var currentType: VDPType {
        lock.withLockUnchecked { selectedType }
    }

    private static func make(_ type: VDPType) -> VideoDisplayProcessor {
        switch type {
        case .builtIn:
            return TMS9918AVDP.shared
        default:
            PICO9918VDP.shared.setChip(type)
            return PICO9918VDP.shared
        }
    }

    /// Fits the VDP `type`. Call it as a `resetSystem` preparation, so it runs on the CPU thread
    /// between instructions and the reset that follows starts the new VDP from power-on.
    static func select(_ type: VDPType) {
        let old = current
        let wasRendering = old.isRenderLoopRunning
        old.detach()
        let new = make(type)
        lock.withLockUnchecked {
            selected = new
            selectedType = type
        }
        MemoryBus.shared.vdp = new
        if (wasRendering) {
            new.startRenderLoop()
        }
    }
}


/// What R0–R7 make of the VRAM tables, for the VDP Explorer and the built-in VDP's renderer.
/// Bitmap-mode masks follow https://www.unige.ch/medecine/nouspikel/ti99/tms9918a.htm#address%20mask
struct VDPRegisterTables: Equatable {
    var mode: TMS9918AVDPMode = .graphics1
    var screenBaseAddr: UInt16 = 0x0000
    var screenLastAddr: UInt16 = 0x02ff
    var colorBaseAddr: UInt16 = 0x0000
    var colorLastAddr: UInt16 = 0x001f
    var colorBitmapMask: UInt16 = 0xffff
    var characterPatternBaseAddr: UInt16 = 0x0000
    var characterPatternLastAddr: UInt16 = 0x07ff
    var characterPatternBitmapMask: UInt16 = 0xffff
    var spriteAttributeBaseAddr: UInt16 = 0x0000
    var spriteAttributeLastAddr: UInt16 = 0x007f
    var spritePatternBaseAddr: UInt16 = 0x0000
    var spritePatternLastAddr: UInt16 = 0x03ff

    init() {}

    init(registers: [UInt8]) {
        let modeNumber = Int(((registers[0] & 0x02) >> 1) | ((registers[1] & 0x18) >> 2))
        mode = TMS9918AVDPMode(rawValue: modeNumber) ?? .graphics1

        screenBaseAddr = (UInt16(registers[2]) & 0x000f) << 10
        if ((mode == .text) || (mode == .bitmaptext)) {
            screenLastAddr = screenBaseAddr + 0x03bf
        } else {
            screenLastAddr = screenBaseAddr + 0x02ff
        }

        spriteAttributeBaseAddr = (UInt16(registers[5]) & 0x007f) << 7
        spriteAttributeLastAddr = spriteAttributeBaseAddr + 0x007f
        spritePatternBaseAddr = (UInt16(registers[6]) & 0x0007) << 11
        spritePatternLastAddr = spritePatternBaseAddr + 0x03ff

        if (mode.isBitmap()) {
            let r3 = UInt16(registers[3])
            colorBaseAddr = (r3 & 0x80) << 6
            colorBitmapMask = ((r3 & 0x7f) << 6) | 0x003f
            colorLastAddr = colorBaseAddr + min(colorBitmapMask, 0x17ff)
            let r4 = UInt16(registers[4]) & 0x07
            characterPatternBaseAddr = (r4 & 0x04) << 11
            characterPatternBitmapMask = (r4 & 0x03) << 11
            if (mode == .bitmaptext) {
                characterPatternBitmapMask |= 0x07ff
            } else {
                characterPatternBitmapMask |= (colorBitmapMask & 0x07ff)
            }
            characterPatternLastAddr = characterPatternBaseAddr + min(characterPatternBitmapMask, 0x17ff)
        } else {
            colorBaseAddr = UInt16(registers[3]) << 6
            colorLastAddr = colorBaseAddr + 0x001f
            colorBitmapMask = 0xffff
            characterPatternBaseAddr = (UInt16(registers[4]) & 0x0007) << 11
            characterPatternLastAddr = characterPatternBaseAddr + 0x07ff
            characterPatternBitmapMask = 0xffff
        }
    }
}


/// Paces a VDP's render thread: frames on a fixed grid anchored at the scheduled time (not
/// the wake time, so the period never drifts). 60 Hz is NTSC, 262 lines per frame; 50 Hz is
/// PAL, 313 lines, as on a TMS9929A.
final class VDPRenderClock {
    static let refreshRateKey = "VideoRefreshRate"
    /// 60 or 50, from Settings > Video. Takes effect at the next frame.
    static var refreshRate = UserDefaults.standard.integer(forKey: refreshRateKey) == 50 ? 50 : 60
    static var frameNanoseconds: UInt64 { refreshRate == 50 ? 20_000_000 : 16_666_667 }
    static var linesPerFrame: Int { refreshRate == 50 ? 313 : 262 }

    private(set) var frameStart: UInt64 = 0
    private var thread: Thread?
    private var stopRequested = false
    private let exited = DispatchSemaphore(value: 0)
    private let name: String

    init(name: String) {
        self.name = name
    }

    var isRunning: Bool { thread != nil }

    /// Spins until `line` of the current frame is due.
    func waitForLine(_ line: Int) {
        Timing.spinUntil(frameStart + UInt64((Double(Self.frameNanoseconds) * Double(line) / Double(Self.linesPerFrame)).rounded()))
    }

    /// Starts calling `renderFrame(frameStart)` once per frame on a new thread.
    func start(_ renderFrame: @escaping (UInt64) -> Void) {
        guard thread == nil else { return }
        stopRequested = false
        let thread = Thread { [weak self] in
            self?.loop(renderFrame)
        }
        thread.name = name
        thread.qualityOfService = .userInteractive
        self.thread = thread
        thread.start()
    }

    /// Asks the render thread to stop after the frame in progress and waits briefly for it.
    func stop() {
        guard thread != nil else { return }
        stopRequested = true
        _ = exited.wait(timeout: .now() + .milliseconds(100))
        thread = nil
    }

    /// For a frame rendered outside the loop (single step).
    func setFrameStartNow() {
        frameStart = DispatchTime.now().uptimeNanoseconds
    }

    private func loop(_ renderFrame: (UInt64) -> Void) {
        Thread.setThreadPriority(1)
        let activity = ProcessInfo().beginActivity(options: .userInitiated, reason: "VDP Rendering")
        var nextFrameTime = DispatchTime.now().uptimeNanoseconds
        while (!stopRequested) {
            Timing.spinUntil(nextFrameTime)
            frameStart = nextFrameTime
            renderFrame(nextFrameTime)

            nextFrameTime += Self.frameNanoseconds
            let now = DispatchTime.now().uptimeNanoseconds
            while (nextFrameTime < now) {
                // Fell a whole frame behind; skip it rather than rendering back to back.
                nextFrameTime += Self.frameNanoseconds
            }
        }
        ProcessInfo().endActivity(activity)
        exited.signal()
    }
}
