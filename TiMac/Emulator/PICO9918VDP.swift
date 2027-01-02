//
//  PICO9918VDP.swift
//  TiMac
//
//  The VDP from visrealm's pico9918-core (MIT, Packages/PICO9918Core): a TMS9918, TMS9918A,
//  F18A, PICO9918 or PICO9918 PRO, chosen in Settings.
//

import Foundation
import CoreGraphics
import os
import PICO9918Core


/// pico9918-core's VDP. One instance; its personality changes with `setChip(_:)`.
///
/// Threads: the core must never see two calls at once, so every call into it holds `lock`.
/// The CPU thread holds it for one port access, the render thread for one scanline. Rendering
/// stays on the render thread, paced per scanline, so programs that poll the status mid-frame
/// see the raster move.
final class PICO9918VDP: VideoDisplayProcessor {
    static let shared = PICO9918VDP()

    /// 512 picture pixels (a TI pixel is two) and 20 of border each side: 10 TI pixels.
    static let frameWidth = 552
    /// The core's progressive frame: 240 virtual lines, 24 of border above and below 192 rows
    /// (none in the F18A's 30-row mode).
    static let maxFrameHeight = 240
    static let vramSize = 0x4000

    private let core: OpaquePointer
    private let lock = OSAllocatedUnfairLock()
    private(set) var type = VDPType.tms9918a
    private let clock = VDPRenderClock(name: "PICO9918 render")

    // Frame geometry the core hands from one frame to the next (render thread)
    private var vPixelScale: UInt8 = 2
    private var vVirtualPixels: UInt16 = 240
    private var triggerScanline: UInt32 = 192

    // INT* to the TMS9901, guarded by `lock`
    private var isInterruptLineAsserted = false

    // The F18A-class GPU is stepped here by elapsed time, after every port access and every
    // scanline, not by the core's own pacing (clock 0), which ran it once per scanline and not
    // in the porch. A CPU that hands the GPU work through VRAM then refills the buffer (the
    // Gigacart video player, 73 us later) overwrote it before the GPU had copied it.
    // Guarded by `lock`.
    private var gpuInstructionsPerSecond: UInt64 = 0
    private var gpuServiceTime: UInt64 = 0
    private var isGPUPaced = false
    /// Catch-up limit for one service, in ns
    private static let maxGPUServiceNanoseconds: UInt64 = 50_000_000
    /// What the core's own pacing runs per line after `pico9918_gpu_set_clock`: 240 lines at 60 Hz
    private static let coreGPUSliceNanoseconds: UInt64 = 1_000_000_000 / (240 * 60)

    private let lineBuffer: UnsafeMutablePointer<UInt16>
    private let pixels: UnsafeMutablePointer<UInt32>
    /// BGR12 (the core's pixels) to 32-bit little-endian XRGB (B, G, R, X in memory), the layout
    /// Core Animation draws without converting.
    private let xrgb: [UInt32]

    private let frameLock = NSLock()
    private var latestFrameSnapshot: VDPFrame?
    private var frameCounter = 0

    /// A copy of VRAM for the VRAM view, refreshed after every frame (and after a reset or
    /// step while paused). Edits in the view are written through `pokeVRAM`.
    let vram = MemoryPool(capacity: PICO9918VDP.vramSize, readOnly: false)
    /// shortcut: the map is cut at 64K (the view addresses it with UInt16), which leaves out
    /// the GPU workspace overflow past >FFFF; widen MemoryPoolViewModel to show it.
    static let debugMapSize = min(Int(pico9918_gpu_mem_size()), 0x10000)
    /// A copy of the whole debug map for the Memory view, refreshed with `vram` while unlocked.
    private let debugMap = MemoryPool(capacity: PICO9918VDP.debugMapSize, readOnly: false)
    private(set) var numActiveSprites = 0
    var debug: Bool = SettingsModel.getDebugVDP()

    private init() {
        core = pico9918_new()
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Self.frameWidth * MemoryLayout<UInt16>.stride, alignment: 4)
        lineBuffer = raw.bindMemory(to: UInt16.self, capacity: Self.frameWidth)
        pixels = UnsafeMutablePointer<UInt32>.allocate(capacity: Self.frameWidth * Self.maxFrameHeight)
        pixels.initialize(repeating: 0xff000000, count: Self.frameWidth * Self.maxFrameHeight)
        xrgb = (0..<4096).map { (bgr: Int) -> UInt32 in
            let r = UInt32(bgr & 0xf) * 17
            let g = UInt32((bgr >> 4) & 0xf) * 17
            let b = UInt32((bgr >> 8) & 0xf) * 17
            return 0xff000000 | (r << 16) | (g << 8) | b
        }
        pico9918_gpu_set_config_save_callback(core, { (_, config, key, userdata) in
            guard let config = config, let userdata = userdata else { return }
            let vdp = Unmanaged<PICO9918VDP>.fromOpaque(userdata).takeUnretainedValue()
            vdp.saveConfig(config, key: key)
        }, Unmanaged.passUnretained(self).toOpaque())
    }

    // MARK: Personality

    var chipName: String {
        switch type {
        case .builtIn, .tms9918a: return "TMS9918A"
        case .tms9918:            return "TMS9918"
        case .f18a:               return "F18A"
        case .pico9918:           return "PICO9918"
        case .pico9918Pro:        return "PICO9918 PRO"
        }
    }

    var isUnlocked: Bool {
        lock.withLockUnchecked { pico9918_unlocked(core) }
    }

    var f18aState: F18AState? {
        guard hasGPU else { return nil }
        return lock.withLockUnchecked {
            guard pico9918_unlocked(core) else { return nil }
            var state = F18AState()
            for i in 0..<64 {
                state.registers[i] = pico9918_debug_reg(core, UInt8(i))
                // The F18A defines the low 12 bits; the core keeps an alpha nibble above them
                state.palette[i] = pico9918_debug_palette(core, UInt8(i)) & 0x0fff
            }
            for i in 0..<16 {
                state.status[i] = pico9918_status_value(core, pico9918_status_register_t(rawValue: UInt32(i)))
                state.gpuRegisters[i] = pico9918_gpu_reg_value(core, UInt8(i))
            }
            state.gpuPC = pico9918_gpu_pc(core)
            state.gpuWP = pico9918_gpu_wp(core)
            state.gpuStatus = pico9918_gpu_status(core)
            state.isGPUArmed = pico9918_debug_gpu_armed(core)
            return state
        }
    }

    private var hasGPU: Bool {
        type == .f18a || type == .pico9918 || type == .pico9918Pro
    }

    private var hasConfig: Bool {
        type == .pico9918 || type == .pico9918Pro
    }

    /// Changes the personality. Only with the render thread stopped (`VDP.select` detaches first).
    func setChip(_ type: VDPType) {
        lock.withLockUnchecked {
            self.type = type
            let chip: pico9918_chip_t
            switch type {
            case .builtIn, .tms9918a: chip = PICO9918_CHIP_TMS9918A
            case .tms9918:            chip = PICO9918_CHIP_TMS9918
            case .f18a:               chip = PICO9918_CHIP_F18A
            case .pico9918:           chip = PICO9918_CHIP_PICO9918
            case .pico9918Pro:        chip = PICO9918_CHIP_PICO9918_PRO
            }
            pico9918_set_chip(core, chip)
            // A reset keeps the mask, so it's cleared here or the new chip would inherit it
            pico9918_debug_set_suppress(core, 0)
            if (hasConfig) {
                loadConfig()
            }
            resetLocked()
        }
    }

    // MARK: PICO9918 configuration block

    /// The board revision the configurator sees: v1.x for the PICO9918, v2.x for the PRO.
    private var hardwareVersion: UInt8 {
        type == .pico9918Pro ? 0x20 : 0x10
    }

    private var configURL: URL? {
        guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        let name = (type == .pico9918Pro) ? "PICO9918PRO.cfg" : "PICO9918.cfg"
        return support.appendingPathComponent("PICO9918", isDirectory: true).appendingPathComponent(name)
    }

    /// Loads the stored block, or makes the defaults (never zeros: the palette is in it).
    /// Caller holds `lock`.
    private func loadConfig() {
        guard let config = pico9918_config(core) else { return }
        let size = Int(PICO9918_CONFIG_BYTES)
        if let url = configURL, let data = try? Data(contentsOf: url), data.count == size {
            data.copyBytes(to: config, count: size)
        } else {
            pico9918_config_defaults(config)
        }
        if (pico9918_config_validate(config, hardwareVersion)) {
            pico9918_config_prepare_save(config, hardwareVersion)
            writeConfig(Data(bytes: config, count: size))
        }
        pico9918_config_apply_now(core, true)
    }

    /// The guest asked to save the block (from inside a scanline, so the file is written later).
    private func saveConfig(_ config: UnsafeMutablePointer<UInt8>, key: UInt8) {
        guard (key == UInt8(PICO9918_CONF_SAVE_TO_FLASH.rawValue)) || (key == UInt8(PICO9918_CONF_SAVE_FORCED.rawValue)) else { return }
        pico9918_config_prepare_save(config, hardwareVersion)
        writeConfig(Data(bytes: config, count: Int(PICO9918_CONFIG_BYTES)))
    }

    private func writeConfig(_ data: Data) {
        guard let url = configURL else { return }
        DispatchQueue.global(qos: .utility).async {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
    }

    // MARK: Reset

    func reset() {
        lock.withLockUnchecked {
            resetLocked()
        }
        if (!clock.isRunning) {
            // Paused: the UI shows only published frames
            renderFrame(paced: false)
        }
    }

    /// Caller holds `lock`.
    private func resetLocked() {
        pico9918_reset(core)
        if (hasGPU) {
            pico9918_gpu_init(core)
            let ips: UInt32
            switch type {
            case .pico9918:    ips = PICO9918_GPU_IPS_CLASSIC
            case .pico9918Pro: ips = PICO9918_GPU_IPS_PRO
            default:           ips = PICO9918_GPU_IPS_F18A
            }
            gpuInstructionsPerSecond = UInt64(ips)
            pico9918_gpu_set_clock(core, 0)
        } else {
            gpuInstructionsPerSecond = 0
        }
        vPixelScale = 2
        vVirtualPixels = UInt16(Self.maxFrameHeight)
        triggerScanline = 192
        updateInterruptLine()
    }

    /// INT* follows the core's interrupt pin (the frame flag with R1's IE bit, and the F18A's
    /// line interrupt). The 9901 is told only when it changes. Caller holds `lock`.
    private func updateInterruptLine() {
        let isAsserted = pico9918_interrupt_status(core)
        if (isAsserted != isInterruptLineAsserted) {
            isInterruptLineAsserted = isAsserted
            TMS9901CRU.shared.setInterruptLine(level: ConsoleCRUBit.vdpInterrupt.rawValue, asserted: isAsserted)
        }
    }

    /// Runs the GPU for the time since it last ran, while the render loop runs. Caller holds `lock`.
    private func serviceGPULocked() {
        guard isGPUPaced, gpuInstructionsPerSecond > 0 else {
            return
        }
        let now = DispatchTime.now().uptimeNanoseconds
        guard now > gpuServiceTime else {
            // Still paying back the time `renderLineLocked` lent
            return
        }
        let elapsed = min(now - gpuServiceTime, Self.maxGPUServiceNanoseconds)
        let instructions = elapsed * gpuInstructionsPerSecond / 1_000_000_000
        guard instructions > 0 else {
            // Leave the time to build up into whole instructions
            return
        }
        gpuServiceTime = now
        _ = pico9918_gpu_step_n(core, UInt32(instructions))
    }

    /// Renders one line into `lineBuffer`. A GPU program that the horizontal trigger wakes can
    /// change the palette of the line it's woken on, so it has to run inside the core's call,
    /// between drawing the line and coloring it: the core's own pacing is on for that line, and
    /// the time is taken off the GPU's next services. A program already running isn't woken, and
    /// keeps to the elapsed time. Caller holds `lock`.
    private func renderLineLocked(_ y: Int, _ scan: inout pico9918_scanline_params_t) {
        serviceGPULocked()
        let wakesGPU = isGPUPaced && gpuInstructionsPerSecond > 0 && !pico9918_debug_gpu_armed(core)
            && (pico9918_debug_reg(core, 50) & UInt8(PICO9918_R50_GPU_HSYNC)) != 0
        if (wakesGPU) {
            pico9918_gpu_set_clock(core, UInt32(gpuInstructionsPerSecond))
        }
        _ = pico9918_frame_scanline(core, UInt16(y), &scan, lineBuffer)
        if (wakesGPU) {
            pico9918_gpu_set_clock(core, 0)
            gpuServiceTime = DispatchTime.now().uptimeNanoseconds
            if (pico9918_debug_gpu_armed(core)) {
                gpuServiceTime += Self.coreGPUSliceNanoseconds
            }
        }
        serviceGPULocked()
    }

    func detach() {
        stopRenderLoop()
        lock.withLockUnchecked {
            if (isInterruptLineAsserted) {
                isInterruptLineAsserted = false
                TMS9901CRU.shared.setInterruptLine(level: ConsoleCRUBit.vdpInterrupt.rawValue, asserted: false)
            }
        }
    }

    // MARK: Ports (CPU thread)

    func mappedRead(_ portAddress: UInt16, instruction: TMS9900Instruction? = nil) -> UInt8 {
        lock.withLockUnchecked {
            if ((portAddress & 0x0002) != 0) {
                let status = pico9918_read_status(core)
                updateInterruptLine()
                serviceGPULocked()
                return status
            }
            let data = pico9918_read_data(core)
            serviceGPULocked()
            return data
        }
    }

    func mappedWrite(_ portAddress: UInt16, _ value: UInt8, instruction: TMS9900Instruction? = nil) {
        lock.withLockUnchecked {
            if ((portAddress & 0x0002) != 0) {
                pico9918_write_addr(core, value)
                // A register write can enable interrupts with the frame flag already set
                updateInterruptLine()
            } else {
                pico9918_write_data(core, value)
            }
            serviceGPULocked()
        }
    }

    // MARK: Rendering

    var isRenderLoopRunning: Bool { clock.isRunning }

    func startRenderLoop() {
        lock.withLockUnchecked {
            isGPUPaced = true
            gpuServiceTime = DispatchTime.now().uptimeNanoseconds
        }
        clock.start { [weak self] _ in
            self?.renderFrame(paced: true)
        }
    }

    func stopRenderLoop() {
        lock.withLockUnchecked {
            isGPUPaced = false
        }
        clock.stop()
    }

    func stepFrame() {
        clock.setFrameStartNow()
        renderFrame(paced: false)
    }

    /// Renders one frame as the board does: the virtual lines (border included), the frame
    /// interrupt at the trigger line, then the porch and the end of frame. Paced, each line
    /// waits for its time on the 262-line grid (313 at 50 Hz), so the trigger (line 216 with
    /// 192 rows) is 70 lines (121 at 50 Hz) before the next frame's first picture line, as on
    /// a TMS9918A (TMS9929A).
    private func renderFrame(paced: Bool) {
        let lines = min(Int(vVirtualPixels), Self.maxFrameHeight)
        var scan = pico9918_scanline_params_t(hVirtualPixels: UInt16(Self.frameWidth), vVirtualPixels: vVirtualPixels,
                                              interlaced: false, interlacedFieldOrder: 0)
        var triggered = false
        // True while every pixel so far is doubled (all modes but 80 columns): the frame is
        // then published at half width, which halves the UI's cost of drawing it
        var isDoubled = true
        for y in 0..<lines {
            if (paced) {
                clock.waitForLine(y)
            }
            lock.withLockUnchecked {
                renderLineLocked(y, &scan)
                if (UInt32(y) == triggerScanline) {
                    pico9918_frame_end_of_scanline(core)
                    triggered = true
                }
                updateInterruptLine()
            }
            if (isDoubled) {
                for x in stride(from: 0, to: Self.frameWidth, by: 2) where lineBuffer[x] != lineBuffer[x + 1] {
                    isDoubled = false
                    break
                }
            }
            let row = pixels + y * Self.frameWidth
            xrgb.withUnsafeBufferPointer { table in
                for x in 0..<Self.frameWidth {
                    row[x] = table[Int(lineBuffer[x] & 0x0fff)]
                }
            }
        }

        let height = lines
        var sprites = 0
        lock.withLockUnchecked {
            if (!hasGPU) {
                // R30 is the core's sprites per line. These chips can't write it, and a reset or a
                // restored state sets it again. 31 is no limit.
                pico9918_debug_reg_write(core, 30, VDP.hasNoSpriteLimit ? 31 : 4)
            }
            if (!triggered) {
                // 30 rows: the trigger is past the last line
                pico9918_frame_end_of_scanline(core)
            }
            pico9918_frame_porch(core)
            var display = pico9918_frame_display_t(displayPixels: 480, interlaced: false,
                                                   vPixelScale: vPixelScale, vVirtualPixels: vVirtualPixels)
            let geometry = pico9918_frame_end(core, 25.0, Float(VDPRenderClock.refreshRate), &display)
            vPixelScale = display.vPixelScale
            vVirtualPixels = display.vVirtualPixels
            triggerScanline = geometry.triggerScanline
            updateInterruptLine()

            _ = pico9918_debug_read(core, 0, vram.bytes.baseAddress, Self.vramSize)
            copyDebugMapLocked()
            let attributes = Int(VDPRegisterTables(registers: registersLocked()).spriteAttributeBaseAddr)
            let bytes = vram.bytes
            sprites = VDPSpriteRow.skipReasons(base: attributes, vr49: pico9918_debug_reg(core, 49),
                                               vr51: pico9918_debug_reg(core, 51), isUnlocked: pico9918_unlocked(core),
                                               byte: { bytes[$0 & (Self.vramSize - 1)] })
                .filter { $0 == nil }.count
        }
        numActiveSprites = sprites
        publishFrame(height: height, halfWidth: isDoubled)
    }

    private func publishFrame(height: Int, halfWidth: Bool) {
        let width = halfWidth ? Self.frameWidth / 2 : Self.frameWidth
        var data = Data(count: width * height * 4)
        data.withUnsafeMutableBytes { raw in
            let out = raw.bindMemory(to: UInt32.self).baseAddress!
            if (halfWidth) {
                for i in 0..<(width * height) {
                    out[i] = pixels[i * 2]
                }
            } else {
                out.update(from: pixels, count: width * height)
            }
        }
        var image: CGImage? = nil
        if let provider = CGDataProvider(data: data as CFData) {
            image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                            bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue),
                            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        }
        frameLock.withLock {
            frameCounter += 1
            latestFrameSnapshot = VDPFrame(counter: frameCounter, image: image, backgroundColorNumber: 0,
                                           isScreenBlanked: false, includesBorder: true,
                                           renderTimeNanoseconds: DispatchTime.now().uptimeNanoseconds - clock.frameStart)
        }
    }

    func latestFrame(ifNewerThan counter: Int) -> VDPFrame? {
        frameLock.withLock {
            guard let snapshot = latestFrameSnapshot, snapshot.counter != counter else { return nil }
            return snapshot
        }
    }

    // MARK: VDP Explorer

    /// Caller holds `lock`.
    private func registersLocked() -> [UInt8] {
        (0..<8).map { pico9918_debug_reg(core, UInt8($0)) }
    }

    var registers: [UInt8] {
        lock.withLockUnchecked { registersLocked() }
    }

    var statusRegister: UInt8 {
        lock.withLockUnchecked { pico9918_peek_status(core) }
    }

    var address: UInt16 {
        get { lock.withLockUnchecked { pico9918_debug_vram_address(core) } }
        set {
            // As the CPU sets a read address: low byte, then the high byte (prefetches)
            lock.withLockUnchecked {
                pico9918_write_addr(core, UInt8(newValue & 0xff))
                pico9918_write_addr(core, UInt8((newValue >> 8) & 0x3f))
            }
        }
    }

    func setRegister(_ register: Int, _ value: UInt8) {
        lock.withLockUnchecked {
            _ = pico9918_debug_reg_write(core, UInt8(register), value)
            updateInterruptLine()
        }
    }

    /// Writes a VRAM view edit to the core and to the view's copy. The screen isn't redrawn:
    /// rendering a scanline also runs the GPU and changes status, so it waits for the next frame.
    func pokeVRAM(_ address: Int, _ value: UInt8) {
        let address = address & (Self.vramSize - 1)
        vram.setByte(address, value)
        lock.withLockUnchecked {
            _ = pico9918_debug_write(core, UInt32(address), vram.bytes.baseAddress! + address, 1)
        }
    }

    func liveVRAMByte(_ address: Int) -> UInt8 {
        var byte: UInt8 = 0
        lock.withLockUnchecked { _ = pico9918_debug_read(core, UInt32(address), &byte, 1) }
        return byte
    }

    func liveVRAM() -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: Self.vramSize)
        lock.withLockUnchecked {
            bytes.withUnsafeMutableBufferPointer { _ = pico9918_debug_read(core, 0, $0.baseAddress, Self.vramSize) }
        }
        return bytes
    }

    // MARK: Debugger

    /// Caller holds `lock`.
    private func copyDebugMapLocked() {
        if (hasGPU && pico9918_unlocked(core)) {
            _ = pico9918_debug_read(core, 0, debugMap.bytes.baseAddress, Self.debugMapSize)
        }
    }

    /// After a debugger edit while paused: the views read the copies, not the core.
    private func refreshCopiesLocked() {
        _ = pico9918_debug_read(core, 0, vram.bytes.baseAddress, Self.vramSize)
        copyDebugMapLocked()
        updateInterruptLine()
    }

    var layerMask: VDPLayerMask? {
        get { lock.withLockUnchecked { VDPLayerMask(rawValue: pico9918_debug_suppress(core)) } }
        set { lock.withLockUnchecked { pico9918_debug_set_suppress(core, newValue?.rawValue ?? 0) } }
    }

    func setStatusRegister(_ register: Int, _ value: UInt8) {
        lock.withLockUnchecked {
            _ = pico9918_debug_status_write(core, UInt8(register), value)
            updateInterruptLine()
        }
    }

    func setPaletteEntry(_ index: Int, _ rgb: UInt16) {
        // PRAM holds each entry big-endian; the write republishes the palette
        let bytes: [UInt8] = [UInt8((rgb >> 8) & 0x0f), UInt8(rgb & 0xff)]
        lock.withLockUnchecked {
            _ = pico9918_debug_write(core, UInt32(Int(PICO9918_MAP_PRAM) + (index & 0x3f) * 2), bytes, 2)
            refreshCopiesLocked()
        }
    }

    func setGPUPC(_ pc: UInt16) {
        lock.withLockUnchecked { pico9918_debug_gpu_set_pc(core, pc) }
    }

    func setGPUWP(_ wp: UInt16) {
        lock.withLockUnchecked { _ = pico9918_debug_gpu_set_wp(core, wp) }
    }

    func setGPUStatus(_ status: UInt16) {
        lock.withLockUnchecked { pico9918_debug_gpu_set_status(core, status) }
    }

    func setGPURegister(_ register: Int, _ value: UInt16) {
        lock.withLockUnchecked {
            pico9918_debug_gpu_set_reg_value(core, UInt8(register & 0x0f), value)
            refreshCopiesLocked()
        }
    }

    /// Only while paused: the render thread, which otherwise paces the GPU, is stopped.
    func stepGPU(_ count: Int) {
        guard !clock.isRunning else { return }
        lock.withLockUnchecked {
            _ = pico9918_debug_gpu_step_n(core, UInt32(count), nil, nil)
            refreshCopiesLocked()
        }
    }

    var debugMemory: MemoryPool? {
        lock.withLockUnchecked { (hasGPU && pico9918_unlocked(core)) ? debugMap : nil }
    }

    /// The layout is the build's, not the chip's, so it is walked once.
    private static let regions: [VDPDebugRegion] = {
        var regions: [VDPDebugRegion] = []
        var start: UInt32 = 0
        while (Int(start) < debugMapSize) {
            var end: UInt32 = 0
            let flags = pico9918_debug_region(start, &end)
            guard flags != 0, end > start else { break }
            regions.append(VDPDebugRegion(start: Int(start), end: min(Int(end), debugMapSize), flags: flags))
            start = end
        }
        return regions
    }()

    var debugRegions: [VDPDebugRegion] { Self.regions }

    func debugWrite(_ address: Int, _ value: UInt8) {
        guard address >= 0, address < Self.debugMapSize else { return }
        lock.withLockUnchecked {
            var byte = value
            if (pico9918_debug_write(core, UInt32(address), &byte, 1) == 1) {
                refreshCopiesLocked()
            }
        }
    }

    var configBytes: [UInt8]? {
        guard hasConfig else { return nil }
        return lock.withLockUnchecked {
            guard let config = pico9918_config(core) else { return nil }
            return Array(UnsafeBufferPointer(start: config, count: Int(PICO9918_CONFIG_BYTES)))
        }
    }
}


// MARK: - Saved state

extension PICO9918VDP {
    /// What pico9918-core's public debug API can read back. Not kept: a half-written address or
    /// palette write and the exact read-ahead byte (the address is set again as a read address).
    private struct SavedState: Codable {
        var type: String
        /// The whole debug map: VRAM, GPU RAM, palette, registers, status
        var map: Data
        var registers: [UInt8]
        var status: [UInt8]
        var isUnlocked: Bool
        var vramAddress: UInt16
        var gpuPC: UInt16
        var gpuWP: UInt16
        var gpuStatus: UInt16
        var isGPUArmed: Bool
        var vPixelScale: UInt8
        var vVirtualPixels: UInt16
        var triggerScanline: UInt32
    }

    private static var fullMapSize: Int { Int(pico9918_gpu_mem_size()) }

    func saveState() throws -> Data {
        let state = lock.withLockUnchecked { () -> SavedState in
            var map = Data(count: Self.fullMapSize)
            map.withUnsafeMutableBytes { raw in
                _ = pico9918_debug_read(core, 0, raw.bindMemory(to: UInt8.self).baseAddress, raw.count)
            }
            return SavedState(type: type.rawValue, map: map,
                              registers: (0..<64).map { pico9918_debug_reg(core, UInt8($0)) },
                              status: (0..<16).map { pico9918_status_value(core, pico9918_status_register_t(rawValue: UInt32($0))) },
                              isUnlocked: pico9918_unlocked(core),
                              vramAddress: pico9918_debug_vram_address(core),
                              gpuPC: pico9918_gpu_pc(core), gpuWP: pico9918_gpu_wp(core), gpuStatus: pico9918_gpu_status(core),
                              isGPUArmed: pico9918_debug_gpu_armed(core),
                              vPixelScale: vPixelScale, vVirtualPixels: vVirtualPixels, triggerScanline: triggerScanline)
        }
        return try PropertyListEncoder().encode(state)
    }

    func restoreState(_ data: Data) throws {
        let state = try PropertyListDecoder().decode(SavedState.self, from: data)
        lock.withLockUnchecked {
            resetLocked()
            if (state.isUnlocked && hasGPU) {
                // The unlock handshake, as a program performs it; the registers are all put back below
                for _ in 0..<2 {
                    pico9918_write_addr(core, UInt8(PICO9918_R57_UNLOCK))
                    pico9918_write_addr(core, 0x80 | UInt8(PICO9918_REG_UNLOCK.rawValue))
                }
                if (!pico9918_unlocked(core)) {
                    print("PICO9918VDP: The saved state was unlocked, but the unlock didn't take")
                }
            }
            // Every writable span of the map (the register and status windows refuse writes)
            state.map.withUnsafeBytes { raw in
                guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return }
                var start: UInt32 = 0
                while (Int(start) < raw.count) {
                    var end: UInt32 = 0
                    let flags = pico9918_debug_region(start, &end)
                    guard flags != 0, end > start else { break }
                    let stop = min(Int(end), raw.count)
                    if ((flags & UInt32(PICO9918_DEBUG_WRITABLE)) != 0) {
                        _ = pico9918_debug_write(core, start, base + Int(start), stop - Int(start))
                    }
                    start = end
                }
            }
            if (state.isGPUArmed && hasGPU) {
                // Arms the GPU at its PC, the way a program starts it (R54, then R55)
                pico9918_write_addr(core, UInt8(state.gpuPC >> 8))
                pico9918_write_addr(core, 0x80 | UInt8(PICO9918_REG_GPU_PC_MSB.rawValue))
                pico9918_write_addr(core, UInt8(state.gpuPC & 0xff))
                pico9918_write_addr(core, 0x80 | UInt8(PICO9918_REG_GPU_PC_LSB.rawValue))
            }
            for (register, value) in state.registers.prefix(64).enumerated() {
                _ = pico9918_debug_reg_write(core, UInt8(register), value)
            }
            if (hasGPU) {
                _ = pico9918_debug_gpu_set_wp(core, state.gpuWP)
                pico9918_debug_gpu_set_status(core, state.gpuStatus)
                pico9918_debug_gpu_set_pc(core, state.gpuPC)
            }
            // Set as a read address one back, so its prefetch leaves the address where it was
            let address = (state.vramAddress &- 1) & 0x3fff
            pico9918_write_addr(core, UInt8(address & 0xff))
            pico9918_write_addr(core, UInt8(address >> 8))
            restoreFrameLocked(state)
        }
        // Draw it (unpaced), then put back what drawing moved: status, geometry
        renderFrame(paced: false)
        lock.withLockUnchecked {
            restoreFrameLocked(state)
            refreshCopiesLocked()
        }
    }

    /// Caller holds `lock`.
    private func restoreFrameLocked(_ state: SavedState) {
        for (register, value) in state.status.prefix(16).enumerated() {
            _ = pico9918_debug_status_write(core, UInt8(register), value)
        }
        vPixelScale = state.vPixelScale
        vVirtualPixels = state.vVirtualPixels
        triggerScanline = state.triggerScanline
        updateInterruptLine()
    }
}
