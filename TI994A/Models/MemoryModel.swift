//
//  MemoryModel.swift
//  TI994A
//
//  Created by Mike Riccio on 1/21/24.
//

import Foundation

class MemoryModel : ObservableObject {
    static let shared = MemoryModel(has32kExpansion: true)
    static let memorySize: Int = 65536

    @Published private(set) var has32kExpansion: Bool
    @Published private(set) var memory: UnsafeMutableBufferPointer<UInt8>

    private let memoryBuffer = UnsafeMutablePointer<UInt8>.allocate(capacity: memorySize)
    
    
    private init(has32kExpansion: Bool) {
        self.has32kExpansion = has32kExpansion
        self.memory = UnsafeMutableBufferPointer<UInt8>(start: memoryBuffer, count: MemoryModel.memorySize)
        
        if let biosURL = Bundle.main.url(forResource: "rom0", withExtension: "bin") {
            do {
                let data = try Data(contentsOf: biosURL)
                data.copyBytes(to: memory, count: 8192)
            } catch {
                fatalError(error.localizedDescription)
            }
        }
        else {
            fatalError("Unable to load BIOS ROM")
        }
    }
    
    public func readByte(_ address: UInt16) -> UInt8 {
        let word = readWord(address)
        if (address & 0x0001 != 0) {
            // Low byte
            return UInt8(word & 0x00ff)
        } else {
            // High byte
            return UInt8((word & 0xff00) >> 8)
        }
    }
    
    public func readWord(_ address: UInt16) -> UInt16 {
        var addr = UInt16(address & 0xfffe)
        if (addr >= 0x4000 && addr < 0x6000) {
            // TODO: DSR read implementation
            print("MemoryModel: Ignoring read from DSR space: address=\(address.hex())")
            return UInt16(0)
        }
        if (addr >= 0x6000 && addr < 0x8000) {
            // TODO: Cartridge read implementation
            print("MemoryModel: Ignoring read from cartridge space: address=\(address.hex())")
            return UInt16(0)
        }
        if (addr >= 0x8400 && addr < 0xa000) {
            // TODO: Mapped read
            print("MemoryModel: Ignoring read from mapped space: address=\(address.hex())")
            return UInt16(0)
        }
        if (addr >= 0x8000 && addr < 0x8400) {
            if ((addr & 0xff00) != UInt16(0x8300)) {
                let newAddr = UInt16(0x8300) | (addr & 0x00ff)
                print("MemoryModel: Mapping read from scratchpad RAM: address=\(address.hex()) to \(newAddr.hex())")
                addr = newAddr
            }
        }
        
        // LSB is accessed first
        let lsb = UInt16(self.memory[Int(addr + 1)])
        let msb = UInt16(self.memory[Int(addr)])
        return (msb << 8) | lsb
    }
    
    public func writeByte(_ address: UInt16, _ value: UInt8) {
        // Implement read-before-write semantics
        var word = readWord(address)
        if (address & 0x0001 != 0) {
            // Low byte
            word = (word & 0x00ff) | UInt16(value)
        } else {
            // High byte
            word = (word & 0xff00) | (UInt16(value) << 8)
        }
        writeWordInternal(address, word)
    }
    
    public func writeWord(_ address: UInt16, _ value: UInt16) {
        // Implement read-before-write semantics
        let _ = readWord(address)
        writeWordInternal(address, value)
    }
    
    private func writeWordInternal(_ address: UInt16, _ value: UInt16) {
        var addr = UInt16(address & 0xfffe)
        if (addr < 0x2000) {
            print("MemoryModel: Ignoring write to ROM: address=\(address.hex()), value=\(value.hex())")
            return
        }
        if (!self.has32kExpansion && ((addr >= 0x2000 && addr < 0x4000) || addr >= 0xa000)) {
            print("MemoryModel: Ignoring write to missing 32k expansion: address=\(address.hex()), value=\(value.hex())")
            return
        }
        if (addr >= 0x4000 && addr < 0x6000) {
            // TODO: DSR write implementation
            print("MemoryModel: Ignoring write to DSR space: address=\(address.hex()), value=\(value.hex())")
            return
        }
        if (addr >= 0x6000 && addr < 0x8000) {
            // TODO: Cartridge write implementation
            print("MemoryModel: Ignoring write to cartridge space: address=\(address.hex()), value=\(value.hex())")
            return
        }
        if (addr >= 0x8400 && addr < 0xa000) {
            // TODO: Mapped read
            print("MemoryModel: Ignoring write to mapped space: address=\(address.hex()), value=\(value.hex())")
            return
        }
        if (addr >= 0x8000 && addr < 0x8400) {
            if ((addr & 0xff00) != UInt16(0x8300)) {
                let newAddr = UInt16(0x8300) | (addr & 0x00ff)
                print("MemoryModel: Mapping write to scratchpad RAM: address=\(address.hex()) to \(newAddr.hex()), value=\(value.hex())")
                addr = newAddr
            }
        }
        self.memory[Int(addr)] = UInt8(value >> 8)
        self.memory[Int(addr + 1)] = UInt8(value & 0x00ff)
        self.objectWillChange.send()
    }
}


public extension UInt8 {
    func hex() -> String {
        return String(format:"%02X", self)
    }
}

public extension UInt16 {
    func hex() -> String {
        return String(format:"%04X", self)
    }
}
