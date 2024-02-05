//
//  TMS9918AVDP.swift
//  TI994A
//
//  Created by Mike Riccio on 2/4/24.
//

import SwiftUI


enum TMS9918AVDPMode {
    case graphics1, text1, multicolor, graphics2
}

class TMS9918AVDP {
    private var memory: MemoryBus
    
    private var screenBaseAddr: UInt16 = 0
    private var colorBaseAddr: UInt16 = 0
    private var characterPatternBaseAddr: UInt16 = 0
    private var spriteAttributeBaseAddr: UInt16 = 0
    private var spritePatternBaseAddr: UInt16 = 0
    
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
    
    
    init(memory: MemoryBus) {
        self.memory = memory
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
