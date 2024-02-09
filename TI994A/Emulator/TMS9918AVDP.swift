//
//  TMS9918AVDP.swift
//  TI994A
//
//  Created by Mike Riccio on 2/4/24.
//

import SwiftUI
import SpriteKit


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
    static let memorySize: Int = 0x4000
    static let screenSize = CGSize(width: 256, height: 192)
    
    private(set) var memory: MemoryPool
    
    var address: UInt16 = UInt16(0x0000)
    var registers: [UInt8] = [0,0,0,0,0,0,0,0]
    private var registerMasks: [UInt8] = [ 0x03, 0xfd, 0x0f, 0xff, 0x07, 0x7f, 0x07, 0xff ]
    var statusRegister: UInt8 = UInt8(0x00)
    var debug: Bool = true

    private var isAddressChanging: Bool = false

    private var mode: TMS9918AVDPMode = .graphics1
    private var screenBaseAddr: UInt16 = 0
    private var colorBaseAddr: UInt16 = 0
    private var characterPatternBaseAddr: UInt16 = 0
    private var spriteAttributeBaseAddr: UInt16 = 0
    private var spritePatternBaseAddr: UInt16 = 0
    
    private var needsScreenRedraw: Bool = false
    private var hasScreenChanged: Bool = true
    private var screenBuffer: UnsafeMutableRawPointer
    private var screenBufferBytes: UnsafeMutablePointer<UInt8>
    private var screenBufferData: Data
    private var screenBufferTexture: SKTexture
    private let screenBufferLock = NSRecursiveLock()


    
#if false
    // Thanks: https://lospec.com/palette-list/tms9918-vdp
    private let colorPalette = [
        Color(hex: 0x000000, alpha: 0.0),   // Transparent
        Color(hex: 0x000000),               // Black
        Color(hex: 0x21c842),               // Medium Green
        Color(hex: 0x5edc78),               // Light Green
        Color(hex: 0x5455ed),               // Dark Blue
        Color(hex: 0x7d76fc),               // Light Blue
        Color(hex: 0xd4524d),               // Dark Red
        Color(hex: 0x42ebf5),               // Cyan
        Color(hex: 0xfc5554),               // Medium Red
        Color(hex: 0xff7978),               // Light Red
        Color(hex: 0xd4c154),               // Dark Yellow
        Color(hex: 0xe6ce80),               // Light Yellow
        Color(hex: 0x21b03b),               // Dark Green
        Color(hex: 0xc95bba),               // Magenta
        Color(hex: 0xcccccc),               // Gray
        Color(hex: 0xffffff)                // White
    ]
#endif
#if false
    // From Classic99
    private let colorPalette = [
        Color(hex: 0x000000, alpha: 0.0),   // Transparent
        Color(hex: 0x000000),               // Black
        Color(hex: 0x20C840),               // Medium Green
        Color(hex: 0x58D878),               // Light Green
        Color(hex: 0x5050E8),               // Dark Blue
        Color(hex: 0x7870F8),               // Light Blue
        Color(hex: 0xD05048),               // Dark Red
        Color(hex: 0x40E8F0),               // Cyan
        Color(hex: 0xF85050),               // Medium Red
        Color(hex: 0xF87878),               // Light Red
        Color(hex: 0xD0C050),               // Dark Yellow
        Color(hex: 0xE0C880),               // Light Yellow
        Color(hex: 0x20B038),               // Dark Green
        Color(hex: 0xC858B8),               // Magenta
        Color(hex: 0x0C8C8C),               // Gray
        Color(hex: 0xF8F8F8)                // White
    ]
#endif
    // From F18A default palette - https://forums.atariage.com/topic/207586-f18a-programming-info-and-resources/
    private let colorPalette = [
        Color(hex: 0x000000, alpha: 0.0),   // Transparent
        Color(hex: 0x000000),               // Black
        Color(hex: 0x22cc33),               // Medium Green
        Color(hex: 0x55dd66),               // Light Green
        Color(hex: 0x5544ff),               // Dark Blue
        Color(hex: 0x7766ff),               // Light Blue
        Color(hex: 0xdd5544),               // Dark Red
        Color(hex: 0x44eeff),               // Cyan
        Color(hex: 0xff5544),               // Medium Red
        Color(hex: 0xff7766),               // Light Red
        Color(hex: 0xddcc33),               // Dark Yellow
        Color(hex: 0xeedd66),               // Light Yellow
        Color(hex: 0x22bb22),               // Dark Green
        Color(hex: 0xcc55cc),               // Magenta
        Color(hex: 0xcccccc),               // Gray
        Color(hex: 0xffffff)                // White
    ]
    
    
    private init() {
        self.memory = MemoryPool(capacity: Self.memorySize, readOnly: false)
        
        let width = Int(Self.screenSize.width)
        let height = Int(Self.screenSize.height)
        let bitsPerComponent = 8
        let bitsPerPixel = 4 * bitsPerComponent
        let bytesPerRow = bitsPerPixel * width / 8
        let screenBufferSize = height * bytesPerRow
        screenBuffer = UnsafeMutableRawPointer.allocate(byteCount: screenBufferSize, alignment: MemoryLayout<UInt8>.alignment)
        screenBufferBytes = screenBuffer.initializeMemory(as: UInt8.self, to: UInt8(0xff))
        screenBufferData = Data(bytesNoCopy: screenBuffer, count: screenBufferSize, deallocator: .none)
        screenBufferTexture = SKTexture(data: screenBufferData, size: Self.screenSize)
    }
    
    func refresh() {
        screenBufferLock.withLock() {
            if (needsScreenRedraw) {
                // TODO: refresh the screen
                for pixel in 0..<Int(Self.screenSize.width * Self.screenSize.height) {
                    let index = pixel * 4
                    screenBufferBytes[index+0] = UInt8(drand48() * 0xff) // R
                    screenBufferBytes[index+1] = UInt8(drand48() * 0xff) // G
                    screenBufferBytes[index+2] = UInt8(drand48() * 0xff) // B
                    screenBufferBytes[index+3] = UInt8(0xff) // A
                }
                
                needsScreenRedraw = false
                hasScreenChanged = true
            }
        }
        
        // Check interrupt-enable bit
        if ((registers[1] & 0x20) != 0) {
            TMS9900CPU.shared.vdpInterrupt()
        }
    }
    
    func getScreenBufferTexture() -> SKTexture {
        return screenBufferTexture
    }
    
    func getScreenBufferTextureIfChaged() -> SKTexture? {
        screenBufferLock.withLock() {
            if (hasScreenChanged) {
                hasScreenChanged = false
                screenBufferTexture = SKTexture(data: screenBufferData, size: Self.screenSize)
                return screenBufferTexture
            }
            return nil
        }
    }
    
    
    func isScreenBlanked() -> Bool {
        return ((registers[1] & 0x40) == 0)
    }
    
    func getBackgroundColor() -> Color {
        return colorPalette[Int(registers[7] & 0x0f)]
    }
    
    
    func mappedRead(_ portAddress: UInt16, instruction: TMS9900Instruction? = nil) -> UInt8 {
        isAddressChanging = false // Reading resets address setting
        
        if ((portAddress & UInt16(0x0002)) != 0) {
            // Read VDP Status Register
            let result: UInt8 = statusRegister
            // Clear the F, 5S, and C bits
            statusRegister = statusRegister & UInt8(0x1f)
            // TODO: Tell VDP it can trigger a new interupt...
            // if result & 0x80...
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
            screenBufferLock.withLock() {
                needsScreenRedraw = true
            }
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
                    
                    colorBaseAddr = UInt16(registers[3]) << 6
                    characterPatternBaseAddr = UInt16(registers[4]) << 11
                    spriteAttributeBaseAddr = UInt16(registers[5]) << 7
                    spritePatternBaseAddr = UInt16(registers[6]) << 11
                }
                needsScreenRedraw = true
            }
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
