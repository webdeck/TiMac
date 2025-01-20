//
//  UIntExtensions.swift
//  TI994A
//
//  Created by Mike Riccio on 2/22/24.
//

import Foundation


public extension UInt8 {
    func hex() -> String {
        return String(format:"%02X", self)
    }
    
    func msb() -> Bool {
        return (self & UInt8(0x80)) != 0
    }
    
    func lsb() -> Bool {
        return (self & UInt8(0x01)) != 0
    }
}

public extension UInt16 {
    func hex() -> String {
        return String(format:"%04X", self)
    }
    
    func msb() -> Bool {
        return (self & UInt16(0x8000)) != 0
    }
    
    func lsb() -> Bool {
        return (self & UInt16(0x0001)) != 0
    }

    func highByte() -> UInt8 {
        return UInt8((self >> 8) & UInt16(0x00ff))
    }

    func lowByte() -> UInt8 {
        return UInt8(self & UInt16(0x00ff))
    }
}

public extension UInt32 {
    func hex() -> String {
        return String(format:"%08X", self)
    }
    
    func msb() -> Bool {
        return (self & UInt32(0x80000000)) != 0
    }
    
    func lsb() -> Bool {
        return (self & UInt32(0x00000001)) != 0
    }
}
