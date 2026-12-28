//
//  TMS9918AVDP.swift
//  TiMac
//
//  Created by Mike Riccio on 2/4/24.
//

import SwiftUI
import Bitmap
import Logging


enum TMS9918AVDPMode: Int {
    case graphics1 = 0
    case graphics2 = 1
    case multicolor = 2
    case bitmaptext = 3
    case text = 4
    case bitmapmulticolor = 5
    case illegal6 = 6
    case illegal7 = 7
    
    func hasSprites() -> Bool {
        switch self {
        case .graphics1, .graphics2, .multicolor, .bitmapmulticolor:
            return true
        default:
            return false
        }
    }
    
    func isBitmap() -> Bool {
        switch self {
        case .graphics2, .bitmaptext, .bitmapmulticolor:
            return true
        default:
            return false
        }
    }
}


/// The original Swift TMS9918A ("Built-in TMS9918A" in Settings).
final class TMS9918AVDP: VideoDisplayProcessor {
    static let shared = TMS9918AVDP()
    
    let memorySize: Int = 0x4000
    let screenWidth = 256
    let screenHeight = 192
    let screenBorder = 20
    let numSprites = 32

    private(set) var memory: MemoryPool
    private(set) var prefetchedByte: UInt8 = 0x00
    
    var address: UInt16 = UInt16(0x0000)
    var registers: [UInt8] = [0,0,0,0,0,0,0,0]
    private var registerMasks: [UInt8] = [ 0x03, 0xfb, 0x0f, 0xff, 0x07, 0x7f, 0x07, 0xff ]
    let reg1FlagScreenEnabled: UInt8 = UInt8(0x40)
    let reg1FlagInterruptsEnabled: UInt8 = UInt8(0x20)
    let reg1FlagSpriteSize: UInt8 = UInt8(0x02)
    let reg1FlagSpriteMag: UInt8 = UInt8(0x01)
    
    private(set) var statusRegister: UInt8 = UInt8(0x00)
    let statusFlagInterrupt: UInt8 = UInt8(0x80)
    let statusFlag5Sprites: UInt8 = UInt8(0x40)
    let statusFlagCoincidence: UInt8 = UInt8(0x20)
    let statusFlagResetOnReadMask: UInt8 = UInt8(0x1f)
    let statusFlagResetSpriteFlagsMask: UInt8 = UInt8(0x9f)
    let statusFlagFifthSpriteNumMask: UInt8 = UInt8(0xe0)

    var debug: Bool = SettingsModel.getDebugVDP()
    
    private static let logger = Logger(label: "ti-vdp")

    private var isAddressChanging: Bool = false

    private(set) var mode: TMS9918AVDPMode = .graphics1
    private(set) var screenBaseAddr: UInt16 =               0x0000
    private(set) var screenLastAddr: UInt16 =               0x02ff
    private(set) var colorBaseAddr: UInt16 =                0x0000
    private(set) var colorLastAddr: UInt16 =                0x001f
    private(set) var colorBitmapMask: UInt16 =              0xffff
    private(set) var characterPatternBaseAddr: UInt16 =     0x0000
    private(set) var characterPatternLastAddr: UInt16 =     0x07ff
    private(set) var characterPatternBitmapMask: UInt16 =   0xffff
    private(set) var spriteAttributeBaseAddr: UInt16 =      0x0000
    private(set) var spriteAttributeLastAddr: UInt16 =      0x007f
    private(set) var spritePatternBaseAddr: UInt16 =        0x0000
    private(set) var spritePatternLastAddr: UInt16 =        0x03ff
    private(set) var numActiveSprites = 0

    private let statusRegisterLock = NSRecursiveLock()
    private(set) var isInterruptLineAsserted = false  // INT* to the TMS9901; guarded by statusRegisterLock
    internal var frameStartTime: dispatch_time_t = 0
    internal var frameUpdateCounter: Int = 0
    private var isRendering: Bool = false
    private var frameSkipCounter: Int = 0
    private var screenBitmap: Bitmap
    private var blankScreenBitmaps = [Bitmap]()

    typealias FrameSnapshot = VDPFrame

    private let frameLock = NSLock()
    private var latestFrameSnapshot: FrameSnapshot?

    private let bitmapColorPalette: [Bitmap.RGBA] = [
        Bitmap.RGBA(r: 0x00, g: 0x00, b: 0x00, a: 0x00),    // 0: Transparent
        Bitmap.RGBA(r: 0x00, g: 0x00, b: 0x00),             // 1: Black
        Bitmap.RGBA(r: 0x22, g: 0xcc, b: 0x33),             // 2: Medium Green
        Bitmap.RGBA(r: 0x55, g: 0xdd, b: 0x66),             // 3: Light Green
        Bitmap.RGBA(r: 0x55, g: 0x44, b: 0xff),             // 4: Dark Blue
        Bitmap.RGBA(r: 0x77, g: 0x66, b: 0xff),             // 5: Light Blue
        Bitmap.RGBA(r: 0xdd, g: 0x55, b: 0x44),             // 6: Dark Red
        Bitmap.RGBA(r: 0x44, g: 0xee, b: 0xff),             // 7: Cyan
        Bitmap.RGBA(r: 0xff, g: 0x55, b: 0x44),             // 8: Medium Red
        Bitmap.RGBA(r: 0xff, g: 0x77, b: 0x66),             // 9: Light Red
        Bitmap.RGBA(r: 0xdd, g: 0xcc, b: 0x33),             // A: Dark Yellow
        Bitmap.RGBA(r: 0xee, g: 0xdd, b: 0x66),             // B: Light Yellow
        Bitmap.RGBA(r: 0x22, g: 0xbb, b: 0x22),             // C: Dark Green
        Bitmap.RGBA(r: 0xcc, g: 0x55, b: 0xcc),             // D: Magenta
        Bitmap.RGBA(r: 0xcc, g: 0xcc, b: 0xcc),             // E: Gray
        Bitmap.RGBA(r: 0xff, g: 0xff, b: 0xff)              // F: White
    ]
            
    
    private init() {
        self.memory = MemoryPool(capacity: memorySize, readOnly: false)
        
        screenBitmap = try! Bitmap(width: screenWidth, height: screenHeight)

        for index in 0..<bitmapColorPalette.count {
            let bitmap = try! Bitmap(width: 1, height: 1)
            bitmap[0,0] = bitmapColorPalette[index]
            try! bitmap.scaleImage(to: CGSize(width: screenWidth + 2*screenBorder, height: screenHeight + 2*screenBorder))
            blankScreenBitmaps.append(bitmap)
        }
        
        reset()
    }
    
    func reset() {
        for i in 0..<registers.count {
            setRegister(i, UInt8(0x00))
        }
        address = UInt16(0x0000)
        prefetchedByte = UInt8(0x00)
        statusRegisterLock.withLock() {
            statusRegister = UInt8(0x00)
            updateInterruptLine()
        }
        isAddressChanging = false
        // Publish the reset (blanked) screen. The render thread is stopped while the CPU is
        // paused, and the UI only shows published frames, so without this it kept showing
        // the last frame from before the reset.
        frameUpdateCounter += 1
        publishFrame()
    }
    
    
    // refresh() is called 60 times per second for NTSC (50 for PAL: 313 lines, see VDPRenderClock)
    // VDP renders 262 lines every 1/60 second:
    //      Top Blanking:       13
    //      Top Border:         27
    //      Active Display:     192
    //      Bottom Border:      24 <- interrupt issued at start of bottom border
    //      Bottom Blanking:    3
    //      VSync:              3
    //
    // 1 second = 1_000_000_000ns
    // 1 frame =    ~16_666_667ns
    // 1 line =         ~63_613ns
    private var frameRenderTime: dispatch_time_t { VDPRenderClock.frameNanoseconds }
    private var numRenderLines: Int { VDPRenderClock.linesPerFrame }
    
    // refresh() starts with the first line of the active display and renders 192 lines, then triggers the VDP interrupt
    // and you have 70 (PAL: 121) more lines before start of active display again where we don't do anything
    func refresh(frameStart: dispatch_time_t = DispatchTime.now().uptimeNanoseconds) {
        frameStartTime = frameStart

        var didRenderThisFrame = false // Track if renderScreen was actually called
        
        #if DEBUG
        // Debug builds are so slowwwwww... render 1/3 of the frames
        let shouldRender = (frameSkipCounter % 3) == 0
        frameSkipCounter += 1 // Increment regardless of whether we render
        if (shouldRender) {
            renderScreen()
            didRenderThisFrame = true
        }
        #else
            // In release builds, always render
            renderScreen()
            didRenderThisFrame = true
        #endif

        // Publish the finished frame for the UI only if one was actually rendered this cycle.
        if (didRenderThisFrame) {
            frameUpdateCounter += 1
            publishFrame()
        }

        // The F bit is set at every vertical blank; the interrupt line follows it only
        // while interrupts are enabled in register 1
        statusRegisterLock.withLock() {
            statusRegister |= statusFlagInterrupt
            updateInterruptLine()
        }
    }

    // MARK: - VideoDisplayProcessor

    let chipName = "TMS9918A (built-in)"
    let isUnlocked = false
    let f18aState: F18AState? = nil
    var vram: MemoryPool { memory }

    func stepFrame() {
        refresh()
    }

    func pokeVRAM(_ address: Int, _ value: UInt8) {
        memory.setByte(address & (memorySize - 1), value)
    }

    func liveVRAMByte(_ address: Int) -> UInt8 { memory.getByte(address) }

    func setStatusRegister(_ register: Int, _ value: UInt8) {
        statusRegisterLock.withLock() {
            statusRegister = value
            updateInterruptLine()
        }
    }

    var isRenderLoopRunning: Bool { renderThread != nil }

    func detach() {
        stopRenderLoop()
        statusRegisterLock.withLock() {
            if (isInterruptLineAsserted) {
                isInterruptLineAsserted = false
                TMS9901CRU.shared.setInterruptLine(level: ConsoleCRUBit.vdpInterrupt.rawValue, asserted: false)
            }
        }
    }

    // MARK: - Render loop
    //
    // The VDP renders on its own thread, paced per scanline, while the CPU thread
    // executes instructions concurrently. Software that polls the status register
    // mid-frame to time VRAM updates against the raster depends on that overlap, so
    // rendering must never run on the CPU thread.

    private var renderThread: Thread?
    private var stopRenderLoopRequested = false
    private let renderLoopExited = DispatchSemaphore(value: 0)

    func startRenderLoop() {
        guard renderThread == nil else { return }
        stopRenderLoopRequested = false

        let thread = Thread { [weak self] in
            self?.renderLoop()
        }
        thread.name = "TMS9918A render"
        thread.qualityOfService = .userInteractive
        renderThread = thread
        thread.start()
    }

    /// Asks the render thread to stop after the frame in progress and waits briefly for it.
    func stopRenderLoop() {
        guard renderThread != nil else { return }
        stopRenderLoopRequested = true
        _ = renderLoopExited.wait(timeout: .now() + .milliseconds(100))
        renderThread = nil
    }

    private func renderLoop() {
        Thread.setThreadPriority(1)
        let activity = ProcessInfo().beginActivity(options: .userInitiated, reason: "VDP Rendering")

        // Frames sit on a fixed 60 or 50 Hz grid anchored at the scheduled time, not the
        // wake time, so the period and the scanline pacing within it never drift.
        var nextFrameTime = DispatchTime.now().uptimeNanoseconds
        while (!stopRenderLoopRequested) {
            Timing.spinUntil(nextFrameTime)
            refresh(frameStart: nextFrameTime)

            nextFrameTime += frameRenderTime
            let now = DispatchTime.now().uptimeNanoseconds
            while (nextFrameTime < now) {
                // Fell a whole frame behind; skip it rather than rendering back to back.
                nextFrameTime += frameRenderTime
            }
        }

        ProcessInfo().endActivity(activity)
        renderLoopExited.signal()
    }


    // Like MAME's check_interrupt: INT* is asserted while both the F bit and the register 1
    // interrupt-enable bit are set, and the 9901 is told only when that changes. Caller must
    // hold statusRegisterLock.
    private func updateInterruptLine() {
        let isAsserted = ((statusRegister & statusFlagInterrupt) != 0) &&
                         ((registers[1] & reg1FlagInterruptsEnabled) != 0)
        if (isAsserted != isInterruptLineAsserted) {
            isInterruptLineAsserted = isAsserted
            TMS9901CRU.shared.setInterruptLine(level: ConsoleCRUBit.vdpInterrupt.rawValue, asserted: isAsserted)
        }
    }
    
    private func delayUntilRenderLine(_ renderLine: Int) {
        Timing.spinUntil(frameStartTime + dispatch_time_t(round(Double(frameRenderTime) * (Double(renderLine) / Double(numRenderLines)))))
    }

    
    // MARK: Screen Bitmap

    func getScreenBitmap() -> Bitmap {
        return screenBitmap
    }

    /// Copies the rendered bitmap into an immutable CGImage on the emulator thread so
    /// the UI never reads pixels while the next frame is being drawn.
    private func publishFrame() {
        let blanked = isScreenBlanked()
        let snapshot = FrameSnapshot(counter: frameUpdateCounter,
                                     image: blanked ? nil : screenBitmap.cgImage,
                                     backgroundColorNumber: getBackgroundColorNumber(),
                                     isScreenBlanked: blanked,
                                     includesBorder: false,
                                     renderTimeNanoseconds: DispatchTime.now().uptimeNanoseconds - frameStartTime)
        frameLock.withLock {
            latestFrameSnapshot = snapshot
        }
    }

    /// Returns the most recent finished frame, or nil if the caller has already seen it.
    func latestFrame(ifNewerThan counter: Int) -> FrameSnapshot? {
        frameLock.withLock {
            guard let snapshot = latestFrameSnapshot, snapshot.counter != counter else {
                return nil
            }
            return snapshot
        }
    }

    
    // MARK: Background Bitmap
    
    func isScreenBlanked() -> Bool {
        return ((registers[1] & reg1FlagScreenEnabled) == 0)
    }
    
    func getBackgroundColorNumber() -> Int {
        return Int(registers[7] & 0x0f)
    }

    func getBlankScreenBitmap() -> Bitmap {
        return blankScreenBitmaps[getBackgroundColorNumber()]
    }

    func getBlankScreenBitmap(colorNumber: Int) -> Bitmap {
        return blankScreenBitmaps[colorNumber & 0x0f]
    }
    

    // MARK: Mapped access for MemoryBus
    
    func mappedRead(_ portAddress: UInt16, instruction: TMS9900Instruction? = nil) -> UInt8 {
        isAddressChanging = false // Reading resets address setting
        var result: UInt8 = 0
        
        if ((portAddress & UInt16(0x0002)) != 0) {
            // Read VDP Status Register
            statusRegisterLock.withLock() {
                result = statusRegister
                // Clear the F, 5S, and C bits; clearing F releases the interrupt line
                statusRegister = statusRegister & statusFlagResetOnReadMask
                updateInterruptLine()
            }
        }
        else {
            // Read VDP data
            result = prefetchedByte
            prefetchedByte = memory.getByte(address)
            address = address.addingReportingOverflow(UInt16(0x0001)).partialValue & UInt16(0x3fff)
        }
        
        return result
    }
    
    func mappedWrite(_ portAddress: UInt16, _ value: UInt8, instruction: TMS9900Instruction? = nil) {
        if ((portAddress & UInt16(0x0002)) != 0) {
            // Write VDP address - first byte is LSB, second byte is MSB
            if (isAddressChanging) {
                // MSB being written
                address = (address & UInt16(0x00ff)) | (UInt16(value) << 8)
                if ((address & UInt16(0x8000)) != 0) {
                    // VDP register write
                    let register: Int = Int(UInt16(address & UInt16(0x0700)) >> 8)
                    let regValue: UInt8 = UInt8(address & UInt16(0x00ff))
                    setRegister(register, regValue)
                }
                
                if ((address & 0xc000) != 0) {
                    // Mask off top two bits, but don't pre-fetch
                    address = address & UInt16(0x3fff)
                } else {
                    prefetchedByte = memory.getByte(address)
                    address = address.addingReportingOverflow(UInt16(0x0001)).partialValue & UInt16(0x3fff)
                }

                if (debug) {
                    TMS9918AVDP.logger.info("mappedWrite(\(portAddress.hex()), \(value.hex())) -> MSB Address: address=\(address.hex())")
                }
            }
            else {
                // LSB being written
                address = (address & UInt16(0xff00)) | UInt16(value)
                if (debug) {
                    TMS9918AVDP.logger.info("mappedWrite(\(portAddress.hex()), \(value.hex())) -> LSB Address: address=\(address.hex())")
                }
            }
            isAddressChanging = !isAddressChanging
        }
        else {
            // Write VDP data
            if (debug) {
                TMS9918AVDP.logger.info("mappedWrite(\(portAddress.hex()), \(value.hex())) -> Write Data:  address=\(address.hex())")
            }
            isAddressChanging = false
            memory.setByte(address, value)
            prefetchedByte = value
            address = address.addingReportingOverflow(UInt16(0x0001)).partialValue & UInt16(0x3fff)
        }
    }
    
    func setRegister(_ register: Int, _ value: UInt8) {
        if (debug) {
            TMS9918AVDP.logger.info("setRegister(\(register), \(value.hex()))")
        }
        
        let oldValue = registers[register]
        if (value != oldValue) {
            registers[register] = value
            
            let maskedValue: UInt8 = value & registerMasks[register]
            if (maskedValue != value) {
                if (debug) {
                    TMS9918AVDP.logger.warning("VDP: Illegal value for register \(register): \(value.hex()) masked to \(maskedValue.hex())")
                }
                registers[register] = maskedValue
            }
            
            // Mode and table addresses (shared with the VDP Explorer)
            if (register < 7) {
                let tables = VDPRegisterTables(registers: registers)
                if (debug && (tables.mode != mode)) {
                    TMS9918AVDP.logger.info("New mode: \(String(describing: tables.mode))")
                }
                mode = tables.mode
                screenBaseAddr = tables.screenBaseAddr
                screenLastAddr = tables.screenLastAddr
                colorBaseAddr = tables.colorBaseAddr
                colorLastAddr = tables.colorLastAddr
                colorBitmapMask = tables.colorBitmapMask
                characterPatternBaseAddr = tables.characterPatternBaseAddr
                characterPatternLastAddr = tables.characterPatternLastAddr
                characterPatternBitmapMask = tables.characterPatternBitmapMask
                spriteAttributeBaseAddr = tables.spriteAttributeBaseAddr
                spriteAttributeLastAddr = tables.spriteAttributeLastAddr
                spritePatternBaseAddr = tables.spritePatternBaseAddr
                spritePatternLastAddr = tables.spritePatternLastAddr
            }

            // Enabling or disabling interrupts with F set raises or releases the line
            if ((register == 1) && (((oldValue ^ value) & reg1FlagInterruptsEnabled) != 0)) {
                statusRegisterLock.withLock() {
                    updateInterruptLine()
                }
            }
        }
    }
    
    
    // MARK: - Render screen
    
    // Changed: Removed '-> Bool' return type.
    private func renderScreen() { 
        if (isRendering) {
            // Bail and drop the frame if already rendering
            return // No longer returns false, just exits
        }
        
        isRendering = true
        
        for renderLine in 0..<screenHeight {
            switch mode {
            case .graphics1:
                renderGraphics1Line(renderLine)
                renderSpritesOnLine(renderLine)
            case .graphics2:
                renderGraphics2Line(renderLine)
                renderSpritesOnLine(renderLine)
            case .text:
                renderTextLine(renderLine)
            case .multicolor:
                renderMulticolorLine(renderLine)
                renderSpritesOnLine(renderLine)
            default:
                // TODO: Render other quasi-modes
                break
            }
            
            delayUntilRenderLine(renderLine + 1)
        }
        
        isRendering = false
        // No longer returns true
    }
    
    private func renderGraphics1Line(_ renderLine: Int) {
        let characterRow = renderLine / 8
        let patternRow = UInt16(renderLine % 8)
        let patternBase = characterPatternBaseAddr + patternRow
        let bitmapRow = screenHeight - 1 - renderLine
        var bitmapCol = 0
        
        var screenAddr = screenBaseAddr + UInt16(characterRow * 32)
        for _ in 0...31 {
            let character: UInt16 = UInt16(memory.getByte(screenAddr))
            let colors = memory.getByte(colorBaseAddr + (character >> 3))
            let foregroundColor = bitmapColorPalette[Int(colors >> 4)]
            let backgroundColor = bitmapColorPalette[Int(colors & 0x0f)]

            var pattern = memory.getByte(patternBase + (character << 3))
            for _ in 0...7 {
                let color = ((pattern & 0x80) != 0) ? foregroundColor : backgroundColor
                screenBitmap[bitmapCol, bitmapRow] = color
                bitmapCol += 1
                pattern = pattern << 1
            }
            
            screenAddr += 1
        }
    }
    
    private func renderGraphics2Line(_ renderLine: Int) {
        let characterRow = renderLine / 8
        let patternRow = UInt16(renderLine % 8)
        let patternBase = characterPatternBaseAddr + patternRow
        let colorBase = colorBaseAddr + patternRow
        let thirdOffset: UInt16 = UInt16(characterRow / 8) << 11
        let bitmapRow = screenHeight - 1 - renderLine
        var bitmapCol = 0
        
        var screenAddr = screenBaseAddr + UInt16(characterRow * 32)
        for _ in 0...31 {
            let character: UInt16 = UInt16(memory.getByte(screenAddr))
            let colorsAddr = colorBase + ((thirdOffset + (character << 3)) & colorBitmapMask)
            let patternAddr = patternBase + ((thirdOffset + (character << 3)) & characterPatternBitmapMask)

            let colors = memory.getByte(colorsAddr)
            let foregroundColor = bitmapColorPalette[Int(colors >> 4)]
            let backgroundColor = bitmapColorPalette[Int(colors & 0x0f)]
            var pattern = memory.getByte(patternAddr)
            for _ in 0...7 {
                let color = ((pattern & 0x80) != 0) ? foregroundColor : backgroundColor
                screenBitmap[bitmapCol, bitmapRow] = color
                bitmapCol += 1
                pattern = pattern << 1
            }
            
            screenAddr += 1
        }
    }
    
    private func renderTextLine(_ renderLine: Int) {
        let row = renderLine / 8
        let patternRow = UInt16(renderLine % 8)
        let patternBase = characterPatternBaseAddr + patternRow
        let bitmapRow = screenHeight - 1 - renderLine
        var bitmapCol = 0
        let foregroundColor = bitmapColorPalette[Int(registers[7] >> 4)]
        let backgroundColor = bitmapColorPalette[Int(registers[7] & 0x0f)]

        // 8 pixel left border
        for _ in 0...7 {
            screenBitmap[bitmapCol, bitmapRow] = backgroundColor
            bitmapCol += 1
        }
                                 
        var screenAddr = screenBaseAddr + UInt16(row * 40)
        for _ in 0...39 {
            let character: UInt16 = UInt16(memory.getByte(screenAddr))
            var pattern = memory.getByte(patternBase + (character << 3))
            for _ in 0...5 {
                let color = ((pattern & 0x80) != 0) ? foregroundColor : backgroundColor
                screenBitmap[bitmapCol, bitmapRow] = color
                bitmapCol += 1
                pattern = pattern << 1
            }
            
            screenAddr += 1
        }

        // 8 pixel right border
        for _ in 0...7 {
            screenBitmap[bitmapCol, bitmapRow] = backgroundColor
            bitmapCol += 1
        }
    }
    
    private func renderMulticolorLine(_ renderLine: Int) {
        let row = renderLine / 8
        let bitmapRow = screenHeight - 1 - renderLine
        var bitmapCol = 0
        let patternOffset = UInt16((row & 0x03) * 2) + UInt16((renderLine / 4) % 2)
        let patternBase = characterPatternBaseAddr + patternOffset

        var screenAddr = screenBaseAddr + UInt16(row * 32)
        for _ in 0...31 {
            let character: UInt16 = UInt16(memory.getByte(screenAddr))
            var pattern = memory.getByte(patternBase + (character << 3))
            for _ in 0...1 {
                let color = bitmapColorPalette[Int((pattern & 0xf0) >> 4)]
                for _ in 0...3 {
                    screenBitmap[bitmapCol, bitmapRow] = color
                    bitmapCol += 1
                }
                pattern = pattern << 4
            }
            
            screenAddr += 1
        }
    }
    

    // MARK: - Render sprites
    
    private func renderSpritesOnLine(_ renderLine: Int) {
        // A blanked screen processes no sprites, so reports no coincidence (as MAME)
        guard (mode.hasSprites() && (registers[1] & reg1FlagScreenEnabled) != 0) else {
            return
        }
        
        let spriteSize = ((registers[1] & reg1FlagSpriteSize) != 0)
        let spritePixels = (spriteSize) ? 16 : 8
        let spriteMag = ((registers[1] & reg1FlagSpriteMag) != 0)
        let effectiveSpritePixels = spritePixels * ((spriteMag) ? 2 : 1)

        // First pass: build out sprite attributes and find sprites on this render line
        var spritesOnRenderLine: [SpriteAttributes] = Array()
        var addr = spriteAttributeBaseAddr
        var numSpritesOnRenderLine = 0
        var lastSpriteNum = numSprites - 1
        for spriteNum in 0..<numSprites {
            let row = memory.getByte(addr)
            if (row == 0xd0) {
                numActiveSprites = spriteNum
                lastSpriteNum = spriteNum
                break
            }
            
            let sprite = SpriteAttributes(
                spriteNum: spriteNum,
                rowByte: row,
                colByte: memory.getByte(addr + 1),
                patternByte: memory.getByte(addr + 2),
                fourthByte: memory.getByte(addr + 3)
            )
            
            let effectiveRow = sprite.effectiveRow
            if ((renderLine >= effectiveRow) && (renderLine < (effectiveRow + effectiveSpritePixels))) {
                spritesOnRenderLine.append(sprite)
                numSpritesOnRenderLine += 1
            }
            
            addr += 4
        }

        // Second pass: render up to 4 sprites on render line and check for coincidence
        var coinc = false
        if (numSpritesOnRenderLine > 0) {
            var coincidencePixels: [Bool] = Array(repeating: false, count: screenWidth)
            if (VDP.hasNoSpriteLimit && numSpritesOnRenderLine > 4) {
                // Drawn first, so under the four a real VDP shows, and left out of coincidence
                for attr in spritesOnRenderLine[4...].reversed() {
                    var unused = [Bool](repeating: false, count: screenWidth)
                    _ = renderSpriteLine(attr: attr, renderLine: renderLine, size: spriteSize, mag: spriteMag, coincidencePixels: &unused)
                }
            }
            for spriteIndex in stride(from: min(3, (numSpritesOnRenderLine - 1)), through: 0, by: -1) {
                let attr = spritesOnRenderLine[spriteIndex]
                if (renderSpriteLine(attr: attr, renderLine: renderLine, size: spriteSize, mag: spriteMag, coincidencePixels: &coincidencePixels)) {
                    coinc = true
                }
            }
        }

        // https://forums.atariage.com/topic/361475-ds994a-v18-released-emulator-for-the-dsdsixlll/?do=findComment&comment=5414550
        // If fifth sprite flag is not set, then status register shows where the scan of the list stopped each line (the >D0 entry, or 31; as MAME), but once it is set, it latches until read
        statusRegisterLock.withLock() {
            if (coinc) {
                statusRegister |= statusFlagCoincidence
            }
            if (numSpritesOnRenderLine > 4) {
                // fifth sprite on row
                numSpritesOnRenderLine = 4
                if ((statusRegister & statusFlag5Sprites) == 0) {
                    // latch fifth sprite number
                    statusRegister = (statusRegister & statusFlagFifthSpriteNumMask) | statusFlag5Sprites | UInt8(spritesOnRenderLine[4].spriteNum & 0x1f)
                }
            }
            else if ((statusRegister & statusFlag5Sprites) == 0) {
                statusRegister = (statusRegister & statusFlagFifthSpriteNumMask) | UInt8(lastSpriteNum & 0x1f)
            }
        }
    }
    
    private func renderSpriteLine(attr: SpriteAttributes, renderLine: Int, size: Bool, mag: Bool, coincidencePixels: inout [Bool]) -> Bool {
        let bitmapRow = (screenHeight - 1) - renderLine
        let effectiveSpritePixels = ((size) ? 16 : 8) * ((mag) ? 2 : 1)
        let patternRow = (renderLine - attr.effectiveRow) / ((mag) ? 2 : 1)
        var patternNum = attr.patternNum
        if (size) {
            // Double size sprites must start with a pattern that is a multiple of four
            patternNum &= 0xfc
        }
        let patternAddr = spritePatternBaseAddr + UInt16(patternNum * 8 + patternRow)
        let spriteCol = attr.effectiveCol
        let color = bitmapColorPalette[attr.colorNum]
        var pattern = memory.getByte(patternAddr)
        var coinc = false
        
        for patternCol in 0..<effectiveSpritePixels {
            if (size && (patternCol == (effectiveSpritePixels / 2))) {
                // Double size sprite - right half is pattern + 2
                pattern = memory.getByte(patternAddr + 8*2)
            }
            let col = spriteCol + patternCol
            if ((col >= 0) && (col < screenWidth) && ((pattern & 0x80) != 0)) {
                // Sprite pixel is on screen and set
                if (coincidencePixels[col]) {
                    // Another sprite has already set this pixel
                    coinc = true
                }
                coincidencePixels[col] = true
                if (attr.colorNum > 0) {
                    screenBitmap[col, bitmapRow] = color
                }
            }
            if (!mag || ((patternCol % 2) == 1)) {
                pattern = pattern << 1
            }
        }
        
        return coinc
    }
}


struct SpriteAttributes {
    var spriteNum: Int
    var row: Int
    var col: Int
    var patternNum: Int
    var earlyClock: Bool
    var colorNum: Int
    
    init(spriteNum: Int, rowByte: UInt8, colByte: UInt8, patternByte: UInt8, fourthByte: UInt8) {
        self.spriteNum = spriteNum
        row = Int(rowByte)
        col = Int(colByte)
        patternNum = Int(patternByte)
        earlyClock = ((fourthByte & 0x80) != 0)
        colorNum = Int(fourthByte & 0x0f)
    }
    
    var effectiveRow: Int {
        if (row > 0xd0) {
            return row - 0xff
        } else {
            return row + 1
        }
    }
    
    var effectiveCol: Int {
        if (earlyClock) {
            return col - 0x20
        } else {
            return col
        }
    }
}


extension Color {
    init(hex: UInt, alpha: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xff) / 255,
            green: Double((hex >> 08) & 0xff) / 255,
            blue: Double((hex >> 00) & 0xff) / 255,
            opacity: alpha
        )
    }
}


// MARK: - Saved state

extension TMS9918AVDP {
    private struct SavedState: Codable {
        var vram: Data
        var prefetchedByte: UInt8
        var address: UInt16
        var registers: [UInt8]
        var statusRegister: UInt8
        var isAddressChanging: Bool
        var isInterruptLineAsserted: Bool
    }

    func saveState() throws -> Data {
        let state = statusRegisterLock.withLock {
            SavedState(vram: Data(UnsafeBufferPointer(memory.bytes)), prefetchedByte: prefetchedByte, address: address,
                       registers: registers, statusRegister: statusRegister, isAddressChanging: isAddressChanging,
                       isInterruptLineAsserted: isInterruptLineAsserted)
        }
        return try PropertyListEncoder().encode(state)
    }

    func restoreState(_ data: Data) throws {
        let state = try PropertyListDecoder().decode(SavedState.self, from: data)
        let count = min(state.vram.count, memorySize)
        state.vram.copyBytes(to: UnsafeMutableBufferPointer(rebasing: memory.bytes[0..<count]), count: count)
        for (register, value) in state.registers.prefix(registers.count).enumerated() {
            setRegister(register, value)
        }
        // Draw the restored screen at once (no raster pacing); drawing can set sprite status
        // flags, so the status is put back afterwards
        frameStartTime = 0
        renderScreen()
        frameStartTime = DispatchTime.now().uptimeNanoseconds
        frameUpdateCounter += 1
        publishFrame()
        address = state.address
        prefetchedByte = state.prefetchedByte
        isAddressChanging = state.isAddressChanging
        statusRegisterLock.withLock {
            statusRegister = state.statusRegister
            updateInterruptLine()
        }
    }
}
