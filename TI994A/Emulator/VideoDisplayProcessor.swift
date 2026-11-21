//
//  VideoDisplayProcessor.swift
//  TI994A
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
    var gpuWP: UInt16 = 0
    var gpuStatus: UInt16 = 0
    /// R0–R15 of the GPU, read from its workspace.
    var gpuRegisters = [UInt16](repeating: 0, count: 16)
    /// SR2 bit 7: a GPU program is running.
    var isGPURunning: Bool { (status[2] & 0x80) != 0 }
}


protocol VideoDisplayProcessor: AnyObject {
    /// The chip's name, for the VDP Explorer.
    var chipName: String { get }
    /// An F18A-class chip has been unlocked by the program.
    var isUnlocked: Bool { get }
    /// The F18A registers, status, palette and GPU, or nil unless an F18A-class chip is unlocked.
    var f18aState: F18AState? { get }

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

    /// The RESET line: registers and status cleared, VRAM kept. Publishes a frame.
    func reset()
    /// Renders one whole frame now (single step while paused).
    func stepFrame()
    /// A VRAM view edit while paused. The screen shows it from the next frame (Step or Resume).
    func pokeVRAM(_ address: Int, _ value: UInt8)

    var isRenderLoopRunning: Bool { get }
    func startRenderLoop()
    func stopRenderLoop()
    /// The most recent finished frame, or nil if the caller has already seen it.
    func latestFrame(ifNewerThan counter: Int) -> VDPFrame?

    /// Taken out of the console: stops rendering and releases its interrupt line.
    func detach()
}


/// The VDPs Settings offers.
enum VDPType: String, CaseIterable, Identifiable {
    case builtIn
    case tms9918
    case tms9918a
    case f18a
    case pico9918
    case pico9918Pro

    var id: String { rawValue }

    var title: String {
        switch self {
        case .builtIn:     return "Built-in TMS9918A"
        case .tms9918:     return "TMS9918 (pico9918-core)"
        case .tms9918a:    return "TMS9918A (pico9918-core)"
        case .f18a:        return "F18A (pico9918-core)"
        case .pico9918:    return "PICO9918 (pico9918-core)"
        case .pico9918Pro: return "PICO9918 PRO (pico9918-core)"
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


/// Paces a VDP's render thread: frames on a fixed 60 Hz grid anchored at the scheduled time
/// (not the wake time, so the period never drifts), 262 NTSC lines per frame.
final class VDPRenderClock {
    static let frameNanoseconds: UInt64 = 16_666_667
    static let linesPerFrame = 262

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
