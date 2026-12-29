//
//  PICO9918VDP.swift
//  TiMac
//
//  The VDP from visrealm's pico9918-core (MIT, Packages/PICO9918Core): a TMS9918, TMS9918A,
//  F18A, PICO9918, PICO9918 PRO or V9938, chosen in Settings.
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
    /// (none in the F18A's 30-row mode). Twice that with double rows: the PICO9918's R0 bit, or a
    /// V9938 interlacing its even and odd pages.
    static let frameHeight = 240
    static let maxFrameHeight = 480
    static let vramSize = 0x4000

    private let core: OpaquePointer
    private let lock = OSAllocatedUnfairLock()
    private(set) var type = VDPType.tms9918a
    private let clock = VDPRenderClock(name: "PICO9918 render")

    // Frame geometry the core hands from one frame to the next (render thread)
    private var vPixelScale: UInt8 = 2
    private var vVirtualPixels: UInt16 = 240
    private var triggerScanline: UInt32 = 192

    /// S#2's VR bit for the line rendered last (`timac_v9938_retrace`), guarded by `lock`
    private var retrace: UInt8 = 0

    // INT* to the TMS9901, guarded by `lock`
    private(set) var isInterruptLineAsserted = false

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
    /// The V9938's 128K and its 64K of expansion RAM, refreshed with `vram`, which stays its first 16K.
    let v9938VRAM = MemoryPool(capacity: Int(TIMAC_V9938_VRAM_BYTES), readOnly: false)
    /// The V9938 answers: `type` is .v9938, or a PICO9918's configuration has it as the base.
    /// Refreshed at resets and after every frame, when the core applies a configuration.
    private(set) var isV9938 = false
    /// shortcut: the map is cut at 64K (the view addresses it with UInt16), which is
    /// all of it now; widen MemoryPoolViewModel if it grows.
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
        case .v9938:              return "V9938"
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
            state.gpuStatus = pico9918_gpu_status(core)
            state.isGPUArmed = pico9918_debug_gpu_armed(core)
            return state
        }
    }

    var v9938State: V9938State? {
        guard isV9938 else { return nil }
        return lock.withLockUnchecked {
            let command = timac_v9938_command(core)
            return V9938State(registers: V9938Registers(bytes: (0..<47).map { pico9918_debug_reg(core, UInt8($0)) }),
                              status: (0..<10).map { timac_v9938_status(core, UInt8($0)) | ($0 == 2 ? retrace : 0) },
                              palette: (0..<16).map { pico9918_debug_palette(core, UInt8($0)) & 0x0fff },
                              command: .init(op: command.op, sourceX: Int(command.sx), sourceY: Int(command.sy),
                                             destinationX: Int(command.dx), destinationY: Int(command.dy)),
                              address: Int(timac_v9938_address(core, 0)))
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
            let chip: pico9918_chip_t?
            switch type {
            case .builtIn, .tms9918a: chip = PICO9918_CHIP_TMS9918A
            case .tms9918:            chip = PICO9918_CHIP_TMS9918
            case .f18a:               chip = PICO9918_CHIP_F18A
            case .pico9918:           chip = PICO9918_CHIP_PICO9918
            case .pico9918Pro:        chip = PICO9918_CHIP_PICO9918_PRO
            case .v9938:              chip = nil
            }
            if let chip = chip {
                pico9918_set_chip(core, chip)
                // A chip without a configuration block drops the V9938 base only when one is applied
                pico9918_config_apply_now(core, true)
            } else {
                timac_v9938_fit(core)
            }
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
        vVirtualPixels = UInt16(Self.frameHeight)
        triggerScanline = 192
        isV9938 = timac_v9938_active(core)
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
        let elapsed = min(now &- gpuServiceTime, Self.maxGPUServiceNanoseconds)
        let instructions = elapsed * gpuInstructionsPerSecond / 1_000_000_000
        guard instructions > 0 else {
            // Leave the time to build up into whole instructions
            return
        }
        gpuServiceTime = now
        _ = pico9918_gpu_step_n(core, UInt32(instructions))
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
        // A14 is MODE and A13 MODE1, which only a V9938 has: the others see the first two ports again
        let port = UInt8((portAddress >> 1) & 3)
        return lock.withLockUnchecked {
            // Before the read, which may clear flags
            let isV9938Status = port == 1 && isV9938
            let isMouseStatus = isV9938Status && GeneveMouse.isMouseMode(pico9918_debug_reg(core, 8))
            let register = isV9938Status ? pico9918_debug_reg(core, 15) : 0
            var value = pico9918_read_port(core, port)
            if (isV9938Status && register == 2) { value |= retrace }
            if isMouseStatus { value = GeneveMouse.shared.status(register, value) }
            if ((port & 1) != 0) {
                updateInterruptLine()
            }
            serviceGPULocked()
            return value
        }
    }

    func mappedWrite(_ portAddress: UInt16, _ value: UInt8, instruction: TMS9900Instruction? = nil) {
        let port = UInt8((portAddress >> 1) & 3)
        lock.withLockUnchecked {
            pico9918_write_port(core, port, value)
            if ((port & 1) != 0) {
                // A register write can enable interrupts with the frame flag already set
                updateInterruptLine()
            }
            serviceGPULocked()
        }
    }

    func isV9938Port(_ portAddress: UInt16) -> Bool {
        guard isV9938, (portAddress & 0x0004) != 0 else { return false }
        return lock.withLockUnchecked { timac_v9938_has_ports(core) }
    }

    var v9938PaletteLatch: UInt8? {
        guard isV9938 else { return nil }
        return lock.withLockUnchecked { UInt8(exactly: timac_v9938_palette_latch(core)) }
    }

    func dataPortAddress(readAhead: Bool) -> Int {
        guard isV9938 else { return (Int(address) - (readAhead ? 1 : 0)) & (Self.vramSize - 1) }
        return lock.withLockUnchecked { Int(timac_v9938_address(core, readAhead ? -1 : 0)) }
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
        // Double rows: two of the core's lines in the time of one
        let doubling = lines > Self.frameHeight ? 2 : 1
        var triggered = false
        // True while every pixel so far is doubled (all modes but 80 columns): the frame is
        // then published at half width, which halves the UI's cost of drawing it
        var isDoubled = true
        for y in 0..<lines {
            if (paced) {
                clock.waitForLine(y / doubling)
            }
            lock.withLockUnchecked {
                _ = pico9918_frame_scanline(core, UInt16(y), &scan, lineBuffer)
                if (isV9938) {
                    // As far as the time this line gave the command engine goes
                    _ = pico9918_cmd_step(core, UInt32.max)
                    retrace = timac_v9938_retrace(core, UInt16(y))
                }
                serviceGPULocked()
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

            isV9938 = timac_v9938_active(core)
            copyVRAMLocked()
            copyDebugMapLocked()
            if (isV9938) {
                sprites = v9938SpriteCountLocked()
                return
            }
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
            if (isV9938) {
                timac_v9938_set_register(core, UInt8(register), value)
            } else {
                _ = pico9918_debug_reg_write(core, UInt8(register), value)
            }
            updateInterruptLine()
        }
    }

    /// Writes a VRAM view edit to the core and to the view's copy. The screen isn't redrawn:
    /// rendering a scanline also runs the GPU and changes status, so it waits for the next frame.
    func pokeVRAM(_ address: Int, _ value: UInt8) {
        if (isV9938) {
            guard (0..<v9938VRAM.capacity).contains(address) else { return }
            lock.withLockUnchecked {
                timac_v9938_vram(core)[address] = value
                v9938VRAM.bytes[address] = value
                if (address < Self.vramSize) {
                    vram.bytes[address] = value
                }
            }
            return
        }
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
            bytes.withUnsafeMutableBufferPointer {
                if (isV9938) {
                    memcpy($0.baseAddress!, timac_v9938_vram(core), Self.vramSize)
                } else {
                    _ = pico9918_debug_read(core, 0, $0.baseAddress, Self.vramSize)
                }
            }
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

    /// Caller holds `lock`.
    private func copyVRAMLocked() {
        if (isV9938) {
            let memory = timac_v9938_vram(core)!
            memcpy(vram.bytes.baseAddress!, memory, Self.vramSize)
            memcpy(v9938VRAM.bytes.baseAddress!, memory, v9938VRAM.capacity)
        } else {
            _ = pico9918_debug_read(core, 0, vram.bytes.baseAddress, Self.vramSize)
        }
    }

    /// Sprites ahead of the terminator. Caller holds `lock`, after `copyVRAMLocked`.
    private func v9938SpriteCountLocked() -> Int {
        let registers = V9938Registers(bytes: (0..<47).map { pico9918_debug_reg(core, UInt8($0)) })
        guard registers.hasSprites else { return 0 }
        return (0..<32).first {
            v9938VRAM.bytes[registers.physical(registers.spriteAttributes($0))] == registers.spriteTerminator
        } ?? 32
    }

    /// After a debugger edit while paused: the views read the copies, not the core.
    private func refreshCopiesLocked() {
        copyVRAMLocked()
        copyDebugMapLocked()
        updateInterruptLine()
    }

    var layerMask: VDPLayerMask? {
        get { lock.withLockUnchecked { VDPLayerMask(rawValue: pico9918_debug_suppress(core)) } }
        set { lock.withLockUnchecked { pico9918_debug_set_suppress(core, newValue?.rawValue ?? 0) } }
    }

    func setStatusRegister(_ register: Int, _ value: UInt8) {
        lock.withLockUnchecked {
            if (isV9938) {
                timac_v9938_set_status(core, UInt8(register), value)
            } else {
                _ = pico9918_debug_status_write(core, UInt8(register), value)
            }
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
        /// nil in states from before pico9918-core 2.0, whose GPU registers are in `map` at `gpuWP`
        var gpuRegisters: [UInt16]?
        var gpuWP: UInt16?
        var gpuStatus: UInt16
        var isGPUArmed: Bool
        var vPixelScale: UInt8
        var vVirtualPixels: UInt16
        var triggerScanline: UInt32
        /// While the V9938 answers: its VRAM with the expansion RAM, and `timac_v9938_save`'s bytes
        var v9938VRAM: Data?
        var v9938: Data?

        /// R0–R15 of the GPU, wherever this state keeps them
        var savedGPURegisters: [UInt16] {
            if let gpuRegisters = gpuRegisters { return gpuRegisters }
            let base = Int(gpuWP ?? 0xFFFE)
            return (0..<16).map { register in
                let at = base + register * 2
                return at + 1 < map.count ? UInt16(map[map.startIndex + at]) << 8 | UInt16(map[map.startIndex + at + 1]) : 0
            }
        }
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
                              gpuPC: pico9918_gpu_pc(core), gpuRegisters: (0..<16).map { pico9918_gpu_reg_value(core, $0) }, gpuStatus: pico9918_gpu_status(core),
                              isGPUArmed: pico9918_debug_gpu_armed(core),
                              vPixelScale: vPixelScale, vVirtualPixels: vVirtualPixels, triggerScanline: triggerScanline,
                              v9938VRAM: isV9938 ? Data(bytes: timac_v9938_vram(core), count: Int(TIMAC_V9938_VRAM_BYTES)) : nil,
                              v9938: isV9938 ? savedV9938Locked() : nil)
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
                    // The palette repeats through its region (GPU RAM there before pico9918-core 2.0)
                    let isPalette = (flags & VDPDebugRegion.palette) != 0
                    let stop = min(isPalette ? Int(start) + 0x100 : Int(end), raw.count)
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
                for (register, value) in state.savedGPURegisters.prefix(16).enumerated() {
                    pico9918_debug_gpu_set_reg_value(core, UInt8(register), value)
                }
                pico9918_debug_gpu_set_status(core, state.gpuStatus)
                pico9918_debug_gpu_set_pc(core, state.gpuPC)
            }
            // Set as a read address one back, so its prefetch leaves the address where it was
            let address = (state.vramAddress &- 1) & 0x3fff
            pico9918_write_addr(core, UInt8(address & 0xff))
            pico9918_write_addr(core, UInt8(address >> 8))
            restoreFrameLocked(state)
            // The rows and border of the frame below: the core otherwise works them out as a frame ends
            var display = pico9918_frame_display_t(displayPixels: 480, interlaced: false,
                                                   vPixelScale: vPixelScale, vVirtualPixels: vVirtualPixels)
            _ = pico9918_frame_geometry(core, &display)
            vPixelScale = display.vPixelScale
            vVirtualPixels = display.vVirtualPixels
        }
        // Draw it (unpaced), then put back what drawing moved: status, geometry, a V9938 command
        renderFrame(paced: false)
        lock.withLockUnchecked {
            restoreFrameLocked(state)
            refreshCopiesLocked()
        }
    }

    /// Caller holds `lock`.
    private func savedV9938Locked() -> Data {
        var data = Data(count: timac_v9938_state_size())
        data.withUnsafeMutableBytes { timac_v9938_save(core, $0.baseAddress) }
        return data
    }

    /// Caller holds `lock`.
    private func restoreFrameLocked(_ state: SavedState) {
        for (register, value) in state.status.prefix(16).enumerated() {
            _ = pico9918_debug_status_write(core, UInt8(register), value)
        }
        if let memory = state.v9938VRAM, let saved = state.v9938, isV9938,
           memory.count == Int(TIMAC_V9938_VRAM_BYTES), saved.count == timac_v9938_state_size() {
            memory.copyBytes(to: timac_v9938_vram(core), count: memory.count)
            saved.withUnsafeBytes { timac_v9938_load(core, $0.baseAddress) }
        } else if (state.v9938 != nil) {
            print("PICO9918VDP: The saved state's V9938 part is from another version and was left out")
        }
        vPixelScale = state.vPixelScale
        vVirtualPixels = state.vVirtualPixels
        triggerScanline = state.triggerScanline
        updateInterruptLine()
    }
}


/// The V9938's video and expansion RAM as the VDP Explorer's VRAM tab pages it.
final class V9938VRAMPages: PagedCardRAM {
    static let name = "VRAM"
    /// What R#14 selects
    static let pageSize = 0x4000
    private let vdp = PICO9918VDP.shared

    var cardRAMStatus: CardRAMStatus {
        let state = vdp.v9938State
        let address = state?.address ?? 0
        return CardRAMStatus(name: Self.name,
                             mode: state?.registers.isPlanar == true
                                 ? "even bytes in >00–>03, odd in >04–>07; >08–>0B expansion"
                                 : ">00–>07 video RAM, >08–>0B expansion",
                             pageSize: Self.pageSize, pageCount: vdp.v9938VRAM.capacity / Self.pageSize,
                             blocks: ["CPU address"],
                             pages: [address < vdp.v9938VRAM.capacity ? address / Self.pageSize : nil])
    }

    func physicalByte(_ offset: Int) -> UInt8 { vdp.v9938VRAM.bytes[offset % vdp.v9938VRAM.capacity] }

    func setPhysicalByte(_ offset: Int, _ value: UInt8) {
        let address = offset % vdp.v9938VRAM.capacity
        vdp.pokeVRAM(address, value)
        Breakpoints.shared.markVRAMEdited(address)
    }

    func ramHeatOffset(_ address: UInt16) -> Int? { nil }
}
