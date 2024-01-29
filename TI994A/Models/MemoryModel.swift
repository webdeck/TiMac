//
//  MemoryModel.swift
//  TI994A
//
//  Created by Mike Riccio on 1/21/24.
//

import Foundation

class MemoryPool : ObservableObject {
    @Published private(set) var bytes: UnsafeMutableBufferPointer<UInt8>
    @Published var readOnly: Bool
    
    private var buffer: UnsafeMutablePointer<UInt8>
    
    init(capacity: Int, readOnly: Bool) {
        self.readOnly = readOnly
        buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: capacity)
        bytes = UnsafeMutableBufferPointer<UInt8>(start: buffer, count: capacity)
        bytes.initialize(repeating: UInt8(0x00))
    }
    
    func loadBIOSFile(name: String, start: Int = 0, count: Int) -> Bool {
        if let biosURL = Bundle.main.url(forResource: name, withExtension: "bin") {
            do {
                let data = try Data(contentsOf: biosURL)
                let buffer = UnsafeMutableBufferPointer<UInt8>(start: buffer + start, count: count)
                data.copyBytes(to: buffer, count: min(count, data.count))
            } catch {
                print("Unable to load BIOS file \(name).bin: \(error.localizedDescription)")
                return false
            }
        }
        else {
            print("Unable to locate BIOS file in resources: \(name).bin")
            return false
        }
        return true
    }
    
    func getByte(_ address: UInt16) -> UInt8 {
        return bytes[Int(address)]
    }
    
    func setByte(_ address: UInt16, _ value: UInt8) {
        if (readOnly) {
            print("MemoryPool: Ignoring write to read-only pool: address=\(address.hex()) value=\(value.hex())")
        } else {
            bytes[Int(address)] = value
            self.objectWillChange.send()
        }
    }
    
    func getWord(_ address: UInt16) -> UInt16 {
        let addr = Int(address & UInt16(0xfffe))
        let lsb = UInt16(bytes[addr + 1])
        let msb = UInt16(bytes[addr])
        return (msb << 8) | lsb
    }
    
    func setWord(_ address: UInt16, _ value: UInt16) {
        if (readOnly) {
            print("MemoryPool: Ignoring write to read-only pool: address=\(address.hex()) value=\(value.hex())")
        } else {
            let addr = Int(address & UInt16(0xfffe))
            bytes[addr + 1] = UInt8(value & UInt16(0x00ff))
            bytes[addr] = UInt8(value >> 8)
            self.objectWillChange.send()
        }
    }
}


class MemoryModel : ObservableObject {
    static let shared = MemoryModel(has32kExpansion: true)
    static let mainMemorySize: Int = 0x10000
    static let mainMemoryBankSize: Int = 0x2000
    static let vdpMemorySize: Int = 0x4000
    static let gromMemorySize: Int = 0x10000
    static let gromMemoryBankSize: Int = 0x2000
    static let gromMemoryBanksRequired: Int = 3

    @Published private(set) var has32kExpansion: Bool
    @Published private(set) var mainMemory: MemoryPool
    @Published private(set) var vdpMemory: MemoryPool
    @Published private(set) var gromMemory: MemoryPool
    
    private init(has32kExpansion: Bool) {
        self.has32kExpansion = has32kExpansion
        self.mainMemory = MemoryPool(capacity: MemoryModel.mainMemorySize, readOnly: false)
        self.vdpMemory = MemoryPool(capacity: MemoryModel.vdpMemorySize, readOnly: false)
        self.gromMemory = MemoryPool(capacity: MemoryModel.gromMemorySize, readOnly: true)

        if (!mainMemory.loadBIOSFile(name: "rom0", count: MemoryModel.mainMemoryBankSize)) {
            fatalError("Missing console ROM")
        }
        
        for gromMemoryBank in 0..<MemoryModel.gromMemoryBanksRequired {
            if (!gromMemory.loadBIOSFile(name: "grom\(gromMemoryBank)",
                                         start: gromMemoryBank * MemoryModel.gromMemoryBankSize,
                                         count: MemoryModel.gromMemoryBankSize)) {
            fatalError("Missing console GROM \(gromMemoryBank)")
            }
        }
    }
    
    
    public func readByte(_ address: UInt16) -> UInt8 {
        let word = readWord(address)
        if (address & UInt16(0x0001) != 0) {
            // Low byte
            return UInt8(word & UInt16(0x00ff))
        } else {
            // High byte
            return UInt8((word & UInt16(0xff00)) >> 8)
        }
    }
    
    public func readWord(_ address: UInt16) -> UInt16 {
        var addr = UInt16(address & UInt16(0xfffe))
        if (addr >= UInt16(0x4000) && addr < UInt16(0x6000)) {
            // TODO: DSR read implementation
            print("MemoryModel: Ignoring read from DSR space: address=\(address.hex())")
            return UInt16(0)
        }
        if (addr >= UInt16(0x6000) && addr < UInt16(0x8000)) {
            // TODO: Cartridge read implementation
            print("MemoryModel: Ignoring read from cartridge space: address=\(address.hex())")
            return UInt16(0)
        }
        if (addr >= UInt16(0x8400) && addr < UInt16(0xa000)) {
            // TODO: Mapped read
            print("MemoryModel: Ignoring read from mapped space: address=\(address.hex())")
            return UInt16(0)
        }
        if (addr >= UInt16(0x8000) && addr < UInt16(0x8400)) {
            if ((addr & UInt16(0xff00)) != UInt16(0x8300)) {
                let newAddr = UInt16(0x8300) | (addr & UInt16(0x00ff))
                print("MemoryModel: Mapping read from scratchpad RAM: address=\(address.hex()) to \(newAddr.hex())")
                addr = newAddr
            }
        }
        
        // LSB is accessed first
        let lsb = UInt16(mainMemory.getByte(addr + 1))
        let msb = UInt16(mainMemory.getByte(addr))
        return (msb << 8) | lsb
    }
    
    public func writeByte(_ address: UInt16, _ value: UInt8) {
        // Implement read-before-write semantics
        var word = readWord(address)
        if (address & UInt16(0x0001) != 0) {
            // Low byte
            word = (word & UInt16(0xff00)) | UInt16(value)
        } else {
            // High byte
            word = (word & UInt16(0x00ff)) | (UInt16(value) << 8)
        }
        writeWordInternal(address, word)
    }
    
    public func writeWord(_ address: UInt16, _ value: UInt16) {
        // Implement read-before-write semantics
        let _ = readWord(address)
        writeWordInternal(address, value)
    }
    
    private func writeWordInternal(_ address: UInt16, _ value: UInt16) {
        var addr = UInt16(address & UInt16(0xfffe))
        if (addr < UInt16(0x2000)) {
            print("MemoryModel: Ignoring write to ROM: address=\(address.hex()), value=\(value.hex())")
            return
        }
        if (!self.has32kExpansion && ((addr >= UInt16(0x2000) && addr < UInt16(0x4000)) || addr >= UInt16(0xa000))) {
            print("MemoryModel: Ignoring write to missing 32k expansion: address=\(address.hex()), value=\(value.hex())")
            return
        }
        if (addr >= UInt16(0x4000) && addr < UInt16(0x6000)) {
            // TODO: DSR write implementation
            print("MemoryModel: Ignoring write to DSR space: address=\(address.hex()), value=\(value.hex())")
            return
        }
        if (addr >= UInt16(0x6000) && addr < UInt16(0x8000)) {
            // TODO: Cartridge write implementation
            print("MemoryModel: Ignoring write to cartridge space: address=\(address.hex()), value=\(value.hex())")
            return
        }
        if (addr >= UInt16(0x8400) && addr < UInt16(0xa000)) {
            // TODO: Mapped read
            print("MemoryModel: Ignoring write to mapped space: address=\(address.hex()), value=\(value.hex())")
            return
        }
        if (addr >= UInt16(0x8000) && addr < UInt16(0x8400)) {
            if ((addr & UInt16(0xff00)) != UInt16(0x8300)) {
                let newAddr = UInt16(0x8300) | (addr & UInt16(0x00ff))
                print("MemoryModel: Mapping write to scratchpad RAM: address=\(address.hex()) to \(newAddr.hex()), value=\(value.hex())")
                addr = newAddr
            }
        }
        
        mainMemory.setByte(addr + 1, UInt8(value & UInt16(0x00ff)))
        mainMemory.setByte(addr, UInt8(value >> 8))
    }
}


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
}
