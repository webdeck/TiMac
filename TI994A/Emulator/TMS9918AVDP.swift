//
//  TMS9918AVDP.swift
//  TI994A
//
//  Created by Mike Riccio on 2/4/24.
//

import SwiftUI
import Bitmap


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


class TMS9918AVDP {
    static let shared = TMS9918AVDP()
    
    let memorySize: Int = 0x4000
    let screenWidth = 256
    let screenHeight = 192
    let screenBorder = 20
    
    private(set) var memory: MemoryPool
    private(set) var prefetchedByte: UInt8 = 0x00
    
    var address: UInt16 = UInt16(0x0000)
    var registers: [UInt8] = [0,0,0,0,0,0,0,0]
    private var registerMasks: [UInt8] = [ 0x03, 0xfb, 0x0f, 0xff, 0x07, 0x7f, 0x07, 0xff ]
    let reg1FlagScreenEnabled: UInt8 = UInt8(0x40)
    let reg1FlagInterruptsEnabled: UInt8 = UInt8(0x20)
    let reg1FlagSpriteSize: UInt8 = UInt8(0x02)
    let reg1FlagSpriteMag: UInt8 = UInt8(0x01)
    
    var statusRegister: UInt8 = UInt8(0x00)
    let statusFlagInterrupt: UInt8 = UInt8(0x80)
    let statusFlag5Sprites: UInt8 = UInt8(0x40)
    let statusFlagCoincidence: UInt8 = UInt8(0x20)
    let statusFlagResetOnReadMask: UInt8 = UInt8(0x1f)
    let statusFlagResetSpriteFlagsMask: UInt8 = UInt8(0x9f)
    
    var debug: Bool = false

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

    private let renderingLock = NSRecursiveLock()
    private var frameStartTime: dispatch_time_t = 0
    private var needsScreenRedraw: Bool = true
    private var needsSpriteRedraw: Bool = true
    private var hasScreenChanged: Bool = true
    private var screenBitmap: Bitmap
    private var spriteBitmap: Bitmap
    private var blankScreenBitmaps = [Bitmap]()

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
        spriteBitmap = try! Bitmap(width: screenWidth, height: screenHeight)

        for index in 0..<bitmapColorPalette.count {
            let bitmap = try! Bitmap(width: 1, height: 1)
            bitmap[0,0] = bitmapColorPalette[index]
            try! bitmap.scaleImage(to: CGSize(width: screenWidth + 2*screenBorder, height: screenHeight + 2*screenBorder))
            blankScreenBitmaps.append(bitmap)
        }
    }
    
    
    // refresh() should be called 60 times per second for NTSC
    // VDP renders 262 lines every 1/60 second:
    //      Top Blanking:       13
    //      Top Border:         27
    //      Active Display:     192
    //      Bottom Border:      24
    //      Bottom Blanking:    3
    //      VSync:              3 <- interrupt issued at start of VSync
    //
    // 1 second = 1_000_000_000ns
    // 1 frame =     16_666_667ns
    // 1 line =          63_613ns
    private let lineRenderTime: dispatch_time_t = 63_613
    
    // refresh() starts with the first line of the active display and renders 192 lines, then waits 27 lines until start of vsync, so 219 total of the 262
    // vdp interrupt is triggered at 219 and then you have 43 more lines before start of active display again
    private let frameRenderTime: dispatch_time_t = dispatch_time_t(round(16_666_667 * 219 / 262))
    
    func refresh() {
        renderingLock.withLock() {
            frameStartTime = DispatchTime.now().uptimeNanoseconds
            if (needsSpriteRedraw) {
                renderScreen()
                renderSprites()
                needsScreenRedraw = false
                needsSpriteRedraw = false
                hasScreenChanged = true
            }
            else if (needsScreenRedraw) {
                renderScreen()
                try! screenBitmap.drawBitmap(spriteBitmap) // reuse last sprite bitmap
                needsScreenRedraw = false
                hasScreenChanged = true
            }
        }
        
        // Delay until 219 lines have been rendered (active display + bottom border + bottom blanking)
        delayUntil(frameStartTime + frameRenderTime)
        
        // Check interrupt-enable bit and status register
        if ((registers[1] & reg1FlagInterruptsEnabled) != 0) {
            // Set both the F bit and the interrupt line
            statusRegister |= statusFlagInterrupt
            TMS9901CRU.shared.writeBit(UInt16(0x0002), false)
            TMS9900CPU.shared.vdpInterrupt()
        }
    }
    
    func isInterruptPending() -> Bool {
        return ((statusRegister & statusFlagInterrupt) != 0)
    }
    
    private func delayUntil(_ targetAwakeTime: dispatch_time_t) {
        var now = DispatchTime.now().uptimeNanoseconds
        while (now < targetAwakeTime) {
            now = DispatchTime.now().uptimeNanoseconds
        }
    }

    
    // MARK: Screen Bitmap
        
    func getScreenBitmap() -> Bitmap {
        return screenBitmap
    }
    
    func getScreenBitmapIfChanged() -> Bitmap? {
        renderingLock.withLock() {
            if (hasScreenChanged) {
                hasScreenChanged = false
                return screenBitmap
            }
            return nil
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
    

    // MARK: Mapped access for MemoryBus
    
    func mappedRead(_ portAddress: UInt16, instruction: TMS9900Instruction? = nil) -> UInt8 {
        isAddressChanging = false // Reading resets address setting
        
        if ((portAddress & UInt16(0x0002)) != 0) {
            // Read VDP Status Register
            let result: UInt8 = statusRegister
            // Clear the F, 5S, and C bits
            statusRegister = statusRegister & statusFlagResetOnReadMask
            // When F bit is cleared, the interrupt signal is cleared as well
            TMS9901CRU.shared.writeBit(UInt16(0x0002), true)
            return result
        }
        else {
            // Read VDP data
            isAddressChanging = false
            let result: UInt8 = prefetchedByte
            prefetchedByte = memory.getByte(address)
            address = address.addingReportingOverflow(UInt16(0x0001)).partialValue & UInt16(0x3fff)
            return result
        }
    }
    
    func mappedWrite(_ portAddress: UInt16, _ value: UInt8, instruction: TMS9900Instruction? = nil) {
        if ((portAddress & UInt16(0x0002)) != 0) {
            // Write VDP address - first byte is LSB, second byte is MSB
            if (isAddressChanging) {
                // MSB being written
                address = address & UInt16(0x00ff) | (UInt16(value) << 8)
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
            }
            else {
                // LSB being written
                address = address & UInt16(0xff00) | UInt16(value)
            }
            isAddressChanging = !isAddressChanging
        }
        else {
            // Write VDP data
            isAddressChanging = false
            if (memory.getByte(address) != value) {
                memory.setByte(address, value)
                
                if (!needsSpriteRedraw && checkIfSpriteRedrawNeeded(address: address)) {
                    needsSpriteRedraw = true
                }
                if (!needsScreenRedraw && checkIfScreenRedrawNeeded(address: address)) {
                    needsScreenRedraw = true
                }
            }
            prefetchedByte = value

            address = address.addingReportingOverflow(UInt16(0x0001)).partialValue & UInt16(0x3fff)
        }
    }
    
    func setRegister(_ register: Int, _ value: UInt8) {
        debugPrint("setRegister(\(register), \(value.hex()))")
        let oldValue = registers[register]
        if (value != oldValue) {
            renderingLock.withLock() {
                registers[register] = value
                
                let maskedValue: UInt8 = value & registerMasks[register]
                if (maskedValue != value) {
                    debugPrint("VDP: Illegal value for register \(register): \(value.hex()) masked to \(maskedValue.hex())")
                    registers[register] = maskedValue
                }
                
                // Determine new mode
                if (register <= 1) {
                    let modeNumber = Int(((registers[0] & UInt8(0x02)) >> 1) | ((registers[1] & UInt8(0x18)) >> 2))
                    if let mode = TMS9918AVDPMode(rawValue: modeNumber) {
                        if (mode != self.mode) {
                            self.mode = mode
                            debugPrint("New mode: \(String(describing: mode))")
                        }
                    } else {
                        print("VDP: Illegal mode: \(modeNumber)")
                    }
                }
    
                // Compute new base addresses
                if (register < 7) {
                    screenBaseAddr = UInt16(registers[2]) << 10
                    if (mode == .text) {
                        screenLastAddr = screenBaseAddr + UInt16(0x03bf)
                    } else {
                        screenLastAddr = screenBaseAddr + UInt16(0x02ff)
                    }
                    
                    spriteAttributeBaseAddr = UInt16(registers[5]) << 7
                    spriteAttributeLastAddr = spriteAttributeBaseAddr + UInt16(0x007f)
                    spritePatternBaseAddr = UInt16(registers[6]) << 11
                    spritePatternLastAddr = spritePatternBaseAddr + UInt16(0x03ff)
                    
                    if (mode.isBitmap()) {
                        // See: https://www.unige.ch/medecine/nouspikel/ti99/tms9918a.htm#address%20mask
                        let r3: UInt16 = UInt16(registers[3])
                        colorBaseAddr = (r3 & 0x80) << 6
                        colorBitmapMask = ((r3 & 0x7f) << 6) | UInt16(0x003f)
                        colorLastAddr = colorBaseAddr + min(colorBitmapMask, UInt16(0x17ff))
                        let r4: UInt16 = UInt16(registers[4]) & UInt16(0x07)
                        characterPatternBaseAddr = (r4 & 0x04) << 11
                        if (mode == .bitmaptext) {
                            characterPatternBitmapMask = ((r4 & 0x03) << 11) | UInt16(0x07ff)
                        } else {
                            characterPatternBitmapMask = colorBitmapMask
                        }
                        characterPatternLastAddr = characterPatternBaseAddr + min(characterPatternBitmapMask, UInt16(0x17ff))
                    }
                    else {
                        colorBaseAddr = UInt16(registers[3]) << 6
                        colorLastAddr = colorBaseAddr + UInt16(0x001f)
                        colorBitmapMask = UInt16(0xffff)
                        characterPatternBaseAddr = UInt16(registers[4]) << 11
                        characterPatternLastAddr = characterPatternBaseAddr + UInt16(0x07ff)
                        characterPatternBitmapMask = UInt16(0xffff)
                    }
                }

                needsScreenRedraw = true
                needsSpriteRedraw = true

                // If interrupts are re-enabled and an interrupt is pending, issue interrupt immediately
                if ((register == 1) && ((oldValue & reg1FlagInterruptsEnabled) == 0) && ((value & reg1FlagInterruptsEnabled) != 0) &&
                    ((statusRegister & statusFlagInterrupt) != 0)) {
                    TMS9901CRU.shared.writeBit(UInt16(0x0002), false)
                    TMS9900CPU.shared.vdpInterrupt()
                }
            }
        }
    }
    
    private func checkIfScreenRedrawNeeded(address: UInt16) -> Bool {
        if (address >= screenBaseAddr && address <= screenLastAddr) {
            return true
        }
        else if (address >= colorBaseAddr && address <= colorLastAddr) {
            return true
        }
        else {
            return (address >= characterPatternBaseAddr && address <= characterPatternLastAddr)
        }
    }

    private func checkIfSpriteRedrawNeeded(address: UInt16) -> Bool {
        if (!mode.hasSprites()) {
            return false
        }
        else if (address >= spriteAttributeBaseAddr && address <= spriteAttributeLastAddr) {
            return true
        }
        else {
            return (address >= spritePatternBaseAddr && address <= spritePatternLastAddr)
        }
    }

    
    // MARK: - Render screen
    
    private func renderScreen() {
        switch mode {
        case .graphics1:
            renderGraphics1()
        case .graphics2:
            renderGraphics2()
        case .text:
            renderText()
        case .multicolor:
            renderMulticolor()
        default:
            // TODO: Render other modes
            break
        }
    }
    
    private func renderGraphics1() {
        for row in 0...23 {
            for col in 0...31 {
                let screenAddr = screenBaseAddr + UInt16(row * 32 + col)
                let character: UInt16 = UInt16(memory.getByte(screenAddr))
                let colors = memory.getByte(colorBaseAddr + (character >> 3))
                let foregroundColor = bitmapColorPalette[Int(colors >> 4)]
                let backgroundColor = bitmapColorPalette[Int(colors & 0x0f)]
                let patternAddr = characterPatternBaseAddr + (character << 3)

                for patternRow in 0...7 {
                    var pattern = memory.getByte(patternAddr + UInt16(patternRow))
                    for patternCol in 0...7 {
                        let color = ((pattern & 0x80) != 0) ? foregroundColor : backgroundColor
                        screenBitmap[col*8+patternCol, (23-row)*8+(7-patternRow)] = color
                        pattern = pattern << 1
                    }
                }
            }
        }
    }
    
    private func renderGraphics2() {
        for row in 0...23 {
            let thirdOffset: UInt16 = UInt16(row / 8) << 11
            for col in 0...31 {
                let screenAddr = screenBaseAddr + UInt16(row * 32 + col)
                let character: UInt16 = UInt16(memory.getByte(screenAddr))
                let colorsAddr = colorBaseAddr + ((thirdOffset + (character << 3)) & colorBitmapMask)
                let patternAddr = characterPatternBaseAddr + ((thirdOffset + (character << 3)) & characterPatternBitmapMask)

                for patternRow in 0...7 {
                    let colors = memory.getByte(colorsAddr + UInt16(patternRow))
                    let foregroundColor = bitmapColorPalette[Int(colors >> 4)]
                    let backgroundColor = bitmapColorPalette[Int(colors & 0x0f)]
                    var pattern = memory.getByte(patternAddr + UInt16(patternRow))
                    for patternCol in 0...7 {
                        let color = ((pattern & 0x80) != 0) ? foregroundColor : backgroundColor
                        screenBitmap[col*8+patternCol, (23-row)*8+(7-patternRow)] = color
                        pattern = pattern << 1
                    }
                }
            }
        }
    }
    
    private func renderText() {
        let foregroundColor = bitmapColorPalette[Int(registers[7] >> 4)]
        let backgroundColor = bitmapColorPalette[Int(registers[7] & 0x0f)]

        // 8 pixel border on left and right sides
        for pixelRow in 0...191 {
            for leftCol in 0...7 {
                screenBitmap[leftCol, pixelRow] = backgroundColor
            }
            for rightCol in 248...255 {
                screenBitmap[rightCol, pixelRow] = backgroundColor
            }
        }
                                 
        for row in 0...23 {
            for col in 0...39 {
                let screenAddr = screenBaseAddr + UInt16(row * 40 + col)
                let character: UInt16 = UInt16(memory.getByte(screenAddr))
                let patternAddr = characterPatternBaseAddr + (character << 3)

                for patternRow in 0...7 {
                    var pattern = memory.getByte(patternAddr + UInt16(patternRow))
                    for patternCol in 0...5 {
                        let color = ((pattern & 0x80) != 0) ? foregroundColor : backgroundColor
                        screenBitmap[col*6+patternCol+8, (23-row)*8+(7-patternRow)] = color
                        pattern = pattern << 1
                    }
                }
            }
        }
    }
    
    private func renderMulticolor() {
        for row in 0...23 {
            for col in 0...31 {
                let screenAddr = screenBaseAddr + UInt16(row * 32 + col)
                let character: UInt16 = UInt16(memory.getByte(screenAddr))
                let patternAddr = characterPatternBaseAddr + (character << 3) + UInt16((row & 0x03) * 2)
                
                for boxRow in 0...1 {
                    var pattern = memory.getByte(patternAddr + UInt16(boxRow))
                    for boxCol in 0...1 {
                        let color = bitmapColorPalette[Int((pattern & 0xf0) >> 4)]
                        for boxRowPixel in 0...3 {
                            for boxColPixel in 0...3 {
                                screenBitmap[col*8+boxCol*4+boxColPixel, (23-row)*8+(7-boxRow*4)-boxRowPixel] = color
                            }
                        }
                        pattern = pattern << 4
                    }
                }
            }
        }
    }
    

    
    // MARK: - Render sprites
    
    private func renderSprites() {
        spriteBitmap = try! Bitmap(width: screenWidth, height: screenHeight)
        statusRegister &= statusFlagResetSpriteFlagsMask // clear sprite flags

        guard (mode.hasSprites()) else {
            return
        }
        
        let spriteSize = ((registers[1] & reg1FlagSpriteSize) != 0)
        let spritePixels = (spriteSize) ? 16 : 8
        let numSprites = 32
        let spriteMag = ((registers[1] & reg1FlagSpriteMag) != 0)
        let effectiveSpritePixels = spritePixels * ((spriteMag) ? 2 : 1)

        // First pass: build out sprite attributes and array of sprites on each row
        var spritesOnRow: [[Int]] = Array(repeating: Array(), count: screenHeight)
        let spriteAttributes = Array<SpriteAttributes>(unsafeUninitializedCapacity: numSprites) { buffer, initializedCount in
            initializedCount = 0
            var addr = spriteAttributeBaseAddr
            
            for spriteNum in 0..<numSprites {
                let row = memory.getByte(addr)
                if (row == 0xd0) {
                    self.numActiveSprites = spriteNum
                    break
                }
                
                let sprite = SpriteAttributes(
                    rowByte: row,
                    colByte: memory.getByte(addr + 1),
                    patternByte: memory.getByte(addr + 2),
                    fourthByte: memory.getByte(addr + 3)
                )
                buffer[spriteNum] = sprite
                
                let effectiveRow = sprite.effectiveRow
                for r in effectiveRow..<(effectiveRow + effectiveSpritePixels) {
                    if ((r >= 0) && (r < screenHeight)) {
                        spritesOnRow[r].append(spriteNum)
                    }
                }
                
                addr += 4
                initializedCount += 1
            }
        }

        // Second pass: render sprites on each row and check for 5th sprite and coincidence
        var fifthSprite = false
        // https://forums.atariage.com/topic/361475-ds994a-v18-released-emulator-for-the-dsdsixlll/?do=findComment&comment=5414550
        // Set fifth sprite to a random number when there is no fifth sprite detected due to Miner2049er bug...
        var fifthSpriteNum = Int.random(in: 0..<numSprites)
        var coincidence = false
        for row in 0..<screenHeight {
            let sprites = spritesOnRow[row]
            var numSpritesOnRow = sprites.count
            if (numSpritesOnRow > 4) {
                // fifth sprite on row
                numSpritesOnRow = 4
                if (!fifthSprite) {
                    fifthSprite = true
                    fifthSpriteNum = sprites[4]
                }
            }
            var coincidencePixels: [Bool] = Array(repeating: false, count: screenWidth)
            for spriteIndex in stride(from: (numSpritesOnRow - 1), through: 0, by: -1) {
                if (renderSpriteRow(attr: spriteAttributes[sprites[spriteIndex]], atScreenRow: row, size: spriteSize, mag: spriteMag, coincidencePixels: &coincidencePixels)) {
                    coincidence = true
                }
            }
        }
        
        // Set status flags
        if (coincidence) {
            statusRegister |= statusFlagCoincidence
        }
        if (fifthSprite) {
            statusRegister |= statusFlag5Sprites
        }
        statusRegister |= UInt8(fifthSpriteNum & 0x1f)
        
        try! screenBitmap.drawBitmap(spriteBitmap)
    }
    
    private func renderSpriteRow(attr: SpriteAttributes, atScreenRow: Int, size: Bool, mag: Bool, coincidencePixels: inout [Bool]) -> Bool {
        let effectiveSpritePixels = ((size) ? 16 : 8) * ((mag) ? 2 : 1)
        let bitmapRow = (screenHeight - 1) - atScreenRow
        let patternRow = (atScreenRow - attr.effectiveRow) / ((mag) ? 2 : 1)
        let patternAddr = spritePatternBaseAddr + UInt16(attr.patternNum * 8 + patternRow)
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
                spriteBitmap[col, bitmapRow] = color
            }
            if (!mag || ((patternCol % 2) == 1)) {
                pattern = pattern << 1
            }
        }
        
        return coinc
    }
    
    
    // MARK: - Debug
    
    private func debugPrint(_ s: String) {
        if (debug) {
            print("VDP: " + s)
        }
    }
}


struct SpriteAttributes {
    var row: Int
    var col: Int
    var patternNum: Int
    var earlyClock: Bool
    var colorNum: Int
    
    init(rowByte: UInt8, colByte: UInt8, patternByte: UInt8, fourthByte: UInt8) {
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
