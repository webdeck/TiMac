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
}

class TMS9918AVDP {
    static let shared = TMS9918AVDP()
    
    let memorySize: Int = 0x4000
    let screenSize = CGSize(width: 256, height: 192)
    let screenBorder = 20
    
    private(set) var memory: MemoryPool
    
    var address: UInt16 = UInt16(0x0000)
    var registers: [UInt8] = [0,0,0,0,0,0,0,0]
    private var registerMasks: [UInt8] = [ 0x03, 0xfd, 0x0f, 0xff, 0x07, 0x7f, 0x07, 0xff ]
    var statusRegister: UInt8 = UInt8(0x00)
    var debug: Bool = true

    private var isAddressChanging: Bool = false

    private var mode: TMS9918AVDPMode = .graphics1
    private var screenBaseAddr: UInt16 =            0x0000
    private var screenLastAddr: UInt16 =            0x02ff
    private var colorBaseAddr: UInt16 =             0x0000
    private var colorLastAddr: UInt16 =             0x001f
    private var characterPatternBaseAddr: UInt16 =  0x0000
    private var characterPatternLastAddr: UInt16 =  0x07ff
    private var spriteAttributeBaseAddr: UInt16 =   0x0000
    private var spriteAttributeLastAddr: UInt16 =   0x007f
    private var spritePatternBaseAddr: UInt16 =     0x0000
    private var spritePatternLastAddr: UInt16 =     0x03ff

    private let screenBufferLock = NSRecursiveLock()
    private var needsScreenRedraw: Bool = false
    private var hasScreenChanged: Bool = true
    private var screenBitmap: Bitmap
    private var blankScreenBitmaps = [Bitmap]()
    
    private let bitmapColorPalette: [Bitmap.RGBA] = [
        Bitmap.RGBA(r: 0x00, g: 0x00, b: 0x00, a: 0x00),    // Transparent
        Bitmap.RGBA(r: 0x00, g: 0x00, b: 0x00),             // Black
        Bitmap.RGBA(r: 0x22, g: 0xcc, b: 0x33),             // Medium Green
        Bitmap.RGBA(r: 0x55, g: 0xdd, b: 0x66),             // Light Green
        Bitmap.RGBA(r: 0x55, g: 0x44, b: 0xff),             // Dark Blue
        Bitmap.RGBA(r: 0x77, g: 0x66, b: 0xff),             // Light Blue
        Bitmap.RGBA(r: 0xdd, g: 0x55, b: 0x44),             // Dark Red
        Bitmap.RGBA(r: 0x44, g: 0xee, b: 0xff),             // Cyan
        Bitmap.RGBA(r: 0xff, g: 0x55, b: 0x44),             // Medium Red
        Bitmap.RGBA(r: 0xff, g: 0x77, b: 0x66),             // Light Red
        Bitmap.RGBA(r: 0xdd, g: 0xcc, b: 0x33),             // Dark Yellow
        Bitmap.RGBA(r: 0xee, g: 0xdd, b: 0x66),             // Light Yellow
        Bitmap.RGBA(r: 0x22, g: 0xbb, b: 0x22),             // Dark Green
        Bitmap.RGBA(r: 0xcc, g: 0x55, b: 0xcc),             // Magenta
        Bitmap.RGBA(r: 0xcc, g: 0xcc, b: 0xcc),             // Gray
        Bitmap.RGBA(r: 0xff, g: 0xff, b: 0xff)              // White
    ]
            
    
    private init() {
        self.memory = MemoryPool(capacity: memorySize, readOnly: false)
        
        let width = Int(screenSize.width)
        let height = Int(screenSize.height)
        screenBitmap = try! Bitmap(width: width, height: height)

        for index in 0..<bitmapColorPalette.count {
            let bitmap = try! Bitmap(width: 1, height: 1)
            bitmap[0,0] = bitmapColorPalette[index]
            try! bitmap.scaleImage(to: CGSize(width: width + 2*screenBorder, height: height + 2*screenBorder))
            blankScreenBitmaps.append(bitmap)
        }
    }
    
    func refresh() {
        screenBufferLock.withLock() {
            if (needsScreenRedraw) {
                switch mode {
                case .graphics1:
                    renderGraphics1()
                default:
                    // TODO: Render other modes
                    break
                }
                
                needsScreenRedraw = false
                hasScreenChanged = true
            }
        }
        
        // Check interrupt-enable bit and status register
        if (((registers[1] & 0x20) != 0) && ((statusRegister & 0x80) == 0)) {
            statusRegister |= 0x80
            TMS9900CPU.shared.vdpInterrupt()
        }
    }
    
    
    func getScreenBitmap() -> Bitmap {
        return screenBitmap
    }
    
    func getBlankScreenBitmap() -> Bitmap {
        return blankScreenBitmaps[Int(registers[7] & 0x0f)]
    }
    
    func getScreenBitmapIfChanged() -> Bitmap? {
        screenBufferLock.withLock() {
            if (hasScreenChanged) {
                hasScreenChanged = false
                return screenBitmap
            }
            return nil
        }
    }
    
    func isScreenBlanked() -> Bool {
        return ((registers[1] & 0x40) == 0)
    }
    
    func getBackgroundColorNumber() -> Int {
        return Int(registers[7] & 0x0f)
    }
    

    func mappedRead(_ portAddress: UInt16, instruction: TMS9900Instruction? = nil) -> UInt8 {
        isAddressChanging = false // Reading resets address setting
        
        if ((portAddress & UInt16(0x0002)) != 0) {
            // Read VDP Status Register
            let result: UInt8 = statusRegister
            // Clear the F, 5S, and C bits
            statusRegister = statusRegister & UInt8(0x1f)
            return result
        }
        else {
            // Read VDP data
            let result: UInt8 = memory.getByte(address)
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
                address = address & UInt16(0x3fff)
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
            memory.setByte(address, value)
            address = address.addingReportingOverflow(UInt16(0x0001)).partialValue & UInt16(0x3fff)
            needsScreenRedraw = checkIfRedrawNeeded(address: address)
        }
    }
    
    func setRegister(_ register: Int, _ value: UInt8) {
        debugPrint("setRegister(\(register), \(value.hex()))")
        let oldValue = registers[register]
        if (value != oldValue) {
            screenBufferLock.withLock() {
                registers[register] = value
                
                let maskedValue: UInt8 = value & registerMasks[register]
                if (maskedValue != value) {
                    print("VDP: Illegal value for register \(register): \(value.hex()) masked to \(maskedValue.hex())")
                    registers[register] = maskedValue
                }
                
                // Determine new mode
                if (register <= 1) {
                    let modeNumber = Int(((registers[0] & UInt8(0x20)) >> 1) | ((registers[1] & UInt8(0x18)) >> 2))
                    if let mode = TMS9918AVDPMode(rawValue: modeNumber) {
                        self.mode = mode
                        debugPrint("New mode: \(String(describing: mode))")
                    } else {
                        print("VDP: Illegal mode: \(modeNumber)")
                    }
                }
    
                // Compute new base addressed
                else if (register < 7) {
                    screenBaseAddr = UInt16(registers[2]) << 10
                    screenLastAddr = screenBaseAddr + UInt16(0x02ff)
                    colorBaseAddr = UInt16(registers[3]) << 6
                    colorLastAddr = colorBaseAddr + UInt16(0x001f)
                    characterPatternBaseAddr = UInt16(registers[4]) << 11
                    characterPatternLastAddr = characterPatternBaseAddr + UInt16(0x07ff)
                    spriteAttributeBaseAddr = UInt16(registers[5]) << 7
                    spriteAttributeLastAddr = spriteAttributeBaseAddr + UInt16(0x007f)
                    spritePatternBaseAddr = UInt16(registers[6]) << 11
                    spritePatternLastAddr = spritePatternBaseAddr + UInt16(0x03ff)
                }
                
                needsScreenRedraw = true
            }
        }
    }
    
    
    private func checkIfRedrawNeeded(address: UInt16) -> Bool {
        // TODO: Take mode into account
        if (address >= screenBaseAddr && address <= screenLastAddr) {
            return true
        }
        else if (address >= colorBaseAddr && address <= colorLastAddr) {
            return true
        }
        else if (address >= characterPatternBaseAddr && address <= characterPatternLastAddr) {
            return true
        }
        else if (address >= spriteAttributeBaseAddr && address <= spriteAttributeLastAddr) {
            return true
        }
        else {
            return (address >= spritePatternBaseAddr && address <= spritePatternLastAddr)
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
        
        for sprite in stride(from: 31, to: 0, by: -1) {
            // TODO: Render sprites
        }
    }

    
    private func debugPrint(_ s: String) {
        if (debug) {
            print("VDP: " + s)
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
