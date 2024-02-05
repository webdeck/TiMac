//
//  TMS9900Status.swift
//  TI994A
//
//  Created by Mike Riccio on 1/31/24.
//

import Foundation


enum TMS9900StatusBit: UInt16 {
    case L =    0x8000  // Logical Greater Than
    case A =    0x4000  // Arithmetic Greater Than
    case EQ =   0x2000  // Equal
    case C =    0x1000  // Carry
    case OV =   0x0800  // Overflow
    case OP =   0x0400  // Odd Parity
    case X =    0x0200  // Extended Operation
    case RES =  0x01f0  // Reserved
    case INT =  0x000f  // Interrupt Mask
}


class TMS9900Status: NSCopying {
    var value: UInt16

    private static let OddParityLookupTable: [Bool] = [
        false,  true,  true, false,  true, false, false,  true,  true, false, false,  true, false,  true,  true, false,
         true, false, false,  true, false,  true,  true, false, false,  true,  true, false,  true, false, false,  true,
         true, false, false,  true, false,  true,  true, false, false,  true,  true, false,  true, false, false,  true,
        false,  true,  true, false,  true, false, false,  true,  true, false, false,  true, false,  true,  true, false,
         true, false, false,  true, false,  true,  true, false, false,  true,  true, false,  true, false, false,  true,
        false,  true,  true, false,  true, false, false,  true,  true, false, false,  true, false,  true,  true, false,
        false,  true,  true, false,  true, false, false,  true,  true, false, false,  true, false,  true,  true, false,
         true, false, false,  true, false,  true,  true, false, false,  true,  true, false,  true, false, false,  true,
         true, false, false,  true, false,  true,  true, false, false,  true,  true, false,  true, false, false,  true,
        false,  true,  true, false,  true, false, false,  true,  true, false, false,  true, false,  true,  true, false,
        false,  true,  true, false,  true, false, false,  true,  true, false, false,  true, false,  true,  true, false,
         true, false, false,  true, false,  true,  true, false, false,  true,  true, false,  true, false, false,  true,
        false,  true,  true, false,  true, false, false,  true,  true, false, false,  true, false,  true,  true, false,
         true, false, false,  true, false,  true,  true, false, false,  true,  true, false,  true, false, false,  true,
         true, false, false,  true, false,  true,  true, false, false,  true,  true, false,  true, false, false,  true,
        false,  true,  true, false,  true, false, false,  true,  true, false, false,  true, false,  true,  true, false
    ]
    

    init(bits: UInt16 = 0) {
        value = bits
    }
    
    func copy(with zone: NSZone? = nil) -> Any {
        return TMS9900Status(bits: value)
    }

    
    func testBit(_ bit: TMS9900StatusBit) -> Bool {
        return ((value & bit.rawValue) != 0)
    }
    
    func setBit(_ bit: TMS9900StatusBit, _ bool: Bool) {
        if (bool) {
            value = value | bit.rawValue
        } else {
            value = value & ~(bit.rawValue)
        }
    }
    
    
    func getInterruptMask() -> Int {
        return Int(value & TMS9900StatusBit.INT.rawValue)
    }
    
    func setInterruptMask(_ mask: UInt16) {
        value = (value & UInt16(0xfff0)) | UInt16(mask & TMS9900StatusBit.INT.rawValue)
    }
    
    func compareWordToZero(_ word: UInt16) {
        setBit(.EQ, (word == 0))
        setBit(.L, (word != 0))
        setBit(.A, ((word != 0) && !word.msb()))
    }
    
    func compareByteToZero(_ byte: UInt8) {
        setBit(.EQ, (byte == 0))
        setBit(.L, (byte != 0))
        setBit(.A, ((byte != 0) && !byte.msb()))
    }
    
    func compareByteOddParity(_ byte: UInt8) {
        // TODO: Could use byte.nonZeroBitCount
        setBit(.OP, TMS9900Status.OddParityLookupTable[Int(byte)])
    }
    
    
    func getRawBits() -> UInt16 {
        return value
    }
    
    func setRawBits(_ bits: UInt16) {
        value = bits
    }
}
